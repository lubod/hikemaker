class_name NatureSystem
extends Node3D

const SPATIAL_CHUNKS := 16
const CORRIDOR_GRID_N := 96
var _terrain_ref: TerrainSystem = null
var _world_size := TerrainMath.WORLD_SIZE
var _half_world := TerrainMath.HALF_WORLD
var _chunk_span := TerrainMath.WORLD_SIZE / float(SPATIAL_CHUNKS)
var _corridor_cell_span := TerrainMath.WORLD_SIZE / float(CORRIDOR_GRID_N)
const HIDDEN_XF := Transform3D(Vector3(0.0001, 0.0, 0.0), Vector3(0.0, 0.0001, 0.0), Vector3(0.0, 0.0, 0.0001), Vector3(0.0, -10000.0, 0.0))

var spruce_foliage_mat: ShaderMaterial
var pine_foliage_mat: ShaderMaterial
var ash_foliage_mat: ShaderMaterial
var grass_mat: ShaderMaterial
var wildflower_mat: ShaderMaterial
var fern_mat: ShaderMaterial
var reed_mat: ShaderMaterial
var aquatic_flora_mat: ShaderMaterial
var lily_mat: ShaderMaterial
var impostor_mat: ShaderMaterial

var spruce_bark_mat: StandardMaterial3D
var pine_bark_mat: StandardMaterial3D
var birch_bark_mat: StandardMaterial3D
var snag_bark_mat: StandardMaterial3D
var mossy_rock_mat: ShaderMaterial

var chunk_buckets: Array = []
var collider_chunks: Array = []
const COL_CELL_M := 8.0
const COL_MARGIN_M := 6.0 # how far from a cell its collider list stays complete
var _col_cells := {}
var _rock_col_templates := {}
var _rock_mesh_chunks: Array = []
var _rock_bodies: Array[StaticBody3D] = []
var _rock_shapes: Array[CollisionShape3D] = []
var _tree_positions: Array = []
var day0_peek := false
var total_tree_count := 0
var tree_variant_count := 18
var photoreal_loaded_count := 0
var photoreal_lod_active := false
var micro_scatter_count := 0
var micro_scatter_models := 0
var _photoreal_foliage_mats: Array[ShaderMaterial] = []
var _photoreal_prop_mats: Array[ShaderMaterial] = []
var _corridor_grid: Array = []
var _corridor_grid_ready := false
var _lod_managed_nodes: Array[Dictionary] = []
var aquatic_kelp_count := 0
var aquatic_weed_count := 0
var aquatic_lily_count := 0
var aquatic_flower_count := 0
var aquatic_stone_count := 0
var aquatic_poked_above_count := 0
var sample_lily_pos := Vector3.ZERO

var _batch_editing := false
var _batch_dirty_rock_chunks := {}

func begin_batch_edit() -> void:
	_batch_editing = true
	_batch_dirty_rock_chunks.clear()

func end_batch_edit() -> void:
	_batch_editing = false
	if not day0_peek:
		for c_idx_var in _batch_dirty_rock_chunks.keys():
			_rebuild_rock_chunk_collider(int(c_idx_var))
	_batch_dirty_rock_chunks.clear()

func setup(terrain: TerrainSystem, animal_polys: Array, caves: CaveSystem = null) -> void:
	_terrain_ref = terrain
	_world_size = terrain.world_size
	_half_world = terrain.half_world
	_chunk_span = _world_size / float(SPATIAL_CHUNKS)
	_corridor_cell_span = _world_size / float(CORRIDOR_GRID_N)
	_init_materials()
	var chunk_count := SPATIAL_CHUNKS * SPATIAL_CHUNKS
	chunk_buckets.resize(chunk_count)
	collider_chunks.resize(chunk_count)
	_rock_mesh_chunks.resize(chunk_count)
	_tree_positions.resize(chunk_count)
	for c in range(chunk_count):
		chunk_buckets[c] = []
		collider_chunks[c] = []
		_rock_mesh_chunks[c] = []
		_tree_positions[c] = []
	_lod_managed_nodes.clear()
	_build_corridor_grid(animal_polys)

	var rng := RandomNumberGenerator.new()
	rng.seed = 42077

	# Load CC0 Poly Haven photogrammetric LOD0 meshes
	var pr_pine_92 := _load_photoreal_mesh("res://assets/models/nature/pine_tree_01/pine_tree_01.gltf", Vector3(4.5, 9.2, 4.5), true, Color.WHITE, 0.08, -1, true, false)
	var pr_pine_74 := _load_photoreal_mesh("res://assets/models/nature/pine_tree_01/pine_tree_01.gltf", Vector3(4.2, 7.4, 4.2), true, Color.WHITE, 0.08, -1, true, false)
	var pr_pine_81 := _load_photoreal_mesh("res://assets/models/nature/pine_tree_01/pine_tree_01.gltf", Vector3(4.2, 8.1, 4.2), true, Color(1.06, 0.98, 0.72), 0.06, -1, true, false)
	var pr_pine_84 := _load_photoreal_mesh("res://assets/models/nature/pine_tree_01/pine_tree_01.gltf", Vector3(4.3, 8.4, 4.3), true, Color.WHITE, 0.08, -1, true, false)
	var pr_pine_66 := _load_photoreal_mesh("res://assets/models/nature/pine_tree_01/pine_tree_01.gltf", Vector3(3.8, 6.6, 3.8), true, Color.WHITE, 0.10, -1, true, false)
	var pr_pine_73 := _load_photoreal_mesh("res://assets/models/nature/pine_tree_01/pine_tree_01.gltf", Vector3(4.0, 7.3, 4.0), true, Color.WHITE, 0.08, -1, true, false)
	var pr_sapling := _load_photoreal_mesh("res://assets/models/nature/pine_sapling_medium/pine_sapling_medium.gltf", Vector3(2.4, 4.7, 2.4), true, Color.WHITE, 0.05, -1, true, false)
	var pr_broad_75 := _load_photoreal_mesh("res://assets/models/nature/tree_small_02/tree_small_02.gltf", Vector3(5.2, 7.5, 5.2), true, Color.WHITE, 0.06, -1, true, false)
	var pr_broad_68 := _load_photoreal_mesh("res://assets/models/nature/tree_small_02/tree_small_02.gltf", Vector3(4.8, 6.8, 4.8), true, Color.WHITE, 0.06, -1, true, false)
	var pr_boulder_lod0 := _load_photoreal_mesh("res://assets/models/nature/rock_moss_set_01/rock_moss_set_01.gltf", Vector3(1.94, 1.66, 1.94), false, Color(0.58, 0.59, 0.58), 0.58, -1, false, false, 0.18, "rock05")
	var pr_cluster_lod0 := _load_photoreal_mesh("res://assets/models/nature/rock_moss_set_01/rock_moss_set_01.gltf", Vector3(2.40, 1.45, 2.20), false, Color(0.58, 0.59, 0.58), 0.60, 0, false, false)
	var pr_slab_lod0 := _load_photoreal_mesh("res://assets/models/nature/rock_moss_set_01/rock_moss_set_01.gltf", Vector3(2.15, 1.05, 1.80), false, Color(0.58, 0.59, 0.58), 0.55, 1, false, false)
	var pr_cliff_lod0 := _load_photoreal_mesh("res://assets/models/nature/namaqualand_cliff_02/namaqualand_cliff_02.gltf", Vector3(1.85, 2.15, 1.25), false, Color(0.56, 0.58, 0.60), 0.46, -1, false, false)
	var pr_log_lod0 := _load_photoreal_mesh("res://assets/models/nature/dead_tree_trunk_02/dead_tree_trunk_02.gltf", Vector3(0.75, 0.75, 4.4), false, Color.WHITE, 0.42, -1, true, true)
	var pr_fern_lod0 := _load_photoreal_mesh("res://assets/models/nature/fern_02/fern_02.gltf", Vector3(1.1, 0.95, 1.1), true, Color.WHITE, 0.0, 0, true, false)
	var pr_shrub_lod0 := _load_photoreal_mesh("res://assets/models/nature/shrub_04/shrub_04.gltf", Vector3(1.3, 1.15, 1.3), true, Color.WHITE, 0.0, -1, true, false)
	var pr_stump_lod0 := _load_photoreal_mesh("res://assets/models/nature/tree_stump_01/tree_stump_01.gltf", Vector3(0.95, 0.88, 0.95), true, Color.WHITE, 0.48, -1, true, false)

	# Balik B photogrammetric near-field ground micro-scatter scans (0-48m)
	var pr_root_cluster := _load_photoreal_mesh("res://assets/models/nature/root_cluster_02/root_cluster_02.gltf", Vector3(0.72, 0.16, 0.72), true, Color(0.56, 0.52, 0.44), 0.76, -1, false, false)
	var pr_dry_branches := _load_photoreal_mesh("res://assets/models/nature/dry_branches_medium_01/dry_branches_medium_01.gltf", Vector3(0.45, 0.18, 1.05), true, Color.WHITE, 0.20, -1, true, true)
	var pr_moss_clump := _load_photoreal_mesh("res://assets/models/nature/moss_01/moss_01.gltf", Vector3(0.32, 0.08, 0.32), true, Color(0.68, 0.96, 0.58), 0.0, 0, true, false)
	var pr_pebble_small := _make_scree_pebble_mesh()
	var pine_cone_mesh := _make_pine_cone_mesh()
	var pine_cone_mat := StandardMaterial3D.new()
	pine_cone_mat.albedo_color = Color(0.42, 0.27, 0.16)
	pine_cone_mat.roughness = 0.88
	pine_cone_mat.vertex_color_use_as_albedo = true
	pine_cone_mat.vertex_color_is_srgb = true
	for pm_cand in [pr_root_cluster, pr_dry_branches, pr_moss_clump, pr_pebble_small]:
		if pm_cand != null:
			micro_scatter_models += 1

	# 18 distinct procedural tree archetypes (LOD1) paired with photogrammetric scans (LOD0)
	var paired_specs := [
		# 0..4: Spruces & Alpine Larch
		{"name": "spruce_spire", "trunk": _make_spruce_trunk_mesh(9.2, 0.44, 0.05, 0.15, 11, 601), "t_mat": spruce_bark_mat, "fol": _make_spruce_canopy_variant(6101, 9.2, 14, 1.65, 2.75, 0.15, 0.0, 0.0), "f_mat": spruce_foliage_mat, "lod0": pr_pine_92},
		{"name": "spruce_broad", "trunk": _make_spruce_trunk_mesh(7.4, 0.46, 0.06, 0.35, 10, 602), "t_mat": spruce_bark_mat, "fol": _make_spruce_canopy_variant(6102, 7.4, 11, 1.50, 3.65, 0.35, 0.0, 0.25), "f_mat": spruce_foliage_mat, "lod0": pr_pine_74},
		{"name": "spruce_windswept", "trunk": _make_spruce_trunk_mesh(6.8, 0.40, 0.06, 0.85, 8, 603), "t_mat": spruce_bark_mat, "fol": _make_spruce_canopy_variant(6103, 6.8, 10, 1.65, 2.95, 0.85, 0.65, 0.10), "f_mat": spruce_foliage_mat, "lod0": pr_pine_66},
		{"name": "spruce_sapling", "trunk": _make_spruce_trunk_mesh(4.7, 0.26, 0.04, 0.12, 6, 604), "t_mat": spruce_bark_mat, "fol": _make_spruce_canopy_variant(6104, 4.7, 8, 0.75, 2.25, 0.12, 0.0, -0.35), "f_mat": spruce_foliage_mat, "lod0": pr_sapling},
		{"name": "larch_alpine", "trunk": _make_larch_trunk_mesh(8.1, 605), "t_mat": pine_bark_mat, "fol": _make_larch_canopy_mesh(6105, 8.1), "f_mat": spruce_foliage_mat, "lod0": pr_pine_81},
		# 5..7: Mountain Pines
		{"name": "pine_tall", "trunk": _make_pine_variant_trunk(8.4, 0.38, 0, 6201), "t_mat": pine_bark_mat, "fol": _make_pine_variant_canopy(8.4, 0.38, 0, 6211), "f_mat": pine_foliage_mat, "lod0": pr_pine_84},
		{"name": "pine_gnarled", "trunk": _make_pine_variant_trunk(6.6, 0.92, 1, 6202), "t_mat": pine_bark_mat, "fol": _make_pine_variant_canopy(6.6, 0.92, 1, 6212), "f_mat": pine_foliage_mat, "lod0": pr_pine_66},
		{"name": "pine_twin", "trunk": _make_pine_variant_trunk(7.3, 0.55, 2, 6203), "t_mat": pine_bark_mat, "fol": _make_pine_variant_canopy(7.3, 0.55, 2, 6213), "f_mat": pine_foliage_mat, "lod0": pr_pine_73},
		# 8..10: Silver Birches (broadleaf LOD0 so birches never morph from conifers)
		{"name": "birch_slender", "trunk": _make_birch_variant_trunk(0, 6301), "t_mat": birch_bark_mat, "fol": _make_birch_variant_canopy(0, 6311), "f_mat": ash_foliage_mat, "lod0": pr_broad_75},
		{"name": "birch_forked", "trunk": _make_birch_variant_trunk(1, 6302), "t_mat": birch_bark_mat, "fol": _make_birch_variant_canopy(1, 6312), "f_mat": ash_foliage_mat, "lod0": pr_broad_68},
		{"name": "birch_clump", "trunk": _make_birch_variant_trunk(2, 6303), "t_mat": birch_bark_mat, "fol": _make_birch_variant_canopy(2, 6313), "f_mat": ash_foliage_mat, "lod0": pr_broad_68},
		# 11..13: Broadleaf Green Ash / Alpine Maple
		{"name": "ash_dome", "trunk": _make_ash_variant_trunk(0, 6401), "t_mat": spruce_bark_mat, "fol": _make_ash_variant_canopy(0, 6411), "f_mat": ash_foliage_mat, "lod0": pr_broad_75},
		{"name": "ash_spreading", "trunk": _make_ash_variant_trunk(1, 6402), "t_mat": spruce_bark_mat, "fol": _make_ash_variant_canopy(1, 6412), "f_mat": ash_foliage_mat, "lod0": pr_broad_68},
		{"name": "ash_leaning", "trunk": _make_ash_variant_trunk(2, 6403), "t_mat": spruce_bark_mat, "fol": _make_ash_variant_canopy(2, 6413), "f_mat": ash_foliage_mat, "lod0": pr_broad_75},
		# 14..15: Krummholz Alpine Pines
		{"name": "krumm_low", "trunk": _make_krummholz_variant_trunk(0), "t_mat": pine_bark_mat, "fol": _make_krummholz_variant_canopy(0, 6511), "f_mat": pine_foliage_mat, "lod0": null},
		{"name": "krumm_flag", "trunk": _make_krummholz_variant_trunk(1), "t_mat": pine_bark_mat, "fol": _make_krummholz_variant_canopy(1, 6512), "f_mat": pine_foliage_mat, "lod0": null}
	]
	for sp_var in paired_specs:
		var sp: Dictionary = sp_var
		sp["buckets"] = _empty_buckets(chunk_count)

	var snag_spire_mesh := _make_snag_variant_mesh(0)
	var snag_forked_mesh := _make_snag_variant_mesh(1)
	var shrub_low_mesh := _make_shrub_variant_mesh(0)
	var shrub_wide_mesh := _make_shrub_variant_mesh(1)
	var fern_mesh := _make_fern_rosette_mesh()
	var grass_mesh := _make_grass_clump_mesh()
	var wildflower_mesh := _make_wildflower_mesh()
	var scree_mesh := _make_scree_pebble_mesh()
	var reed_mesh := _make_reed_clump_mesh()
	var boulder_mesh := _make_highpoly_boulder_mesh(1.4)
	var boulder_top_verts := PackedVector3Array()
	var face_verts := pr_boulder_lod0.get_faces() if pr_boulder_lod0 != null else boulder_mesh.get_faces()
	var max_b_y := -999.0
	for fv in face_verts:
		if fv.y > max_b_y:
			max_b_y = fv.y
	var cap_cut := maxf(0.25, max_b_y - 0.22)
	for fi in range(face_verts.size()):
		var fv := face_verts[fi]
		if fv.y >= cap_cut:
			var dup := false
			for existing in boulder_top_verts:
				if existing.distance_squared_to(fv) < 0.04:
					dup = true
					break
			if not dup:
				boulder_top_verts.append(fv)
				if boulder_top_verts.size() >= 64:
					break
	if boulder_top_verts.is_empty():
		boulder_top_verts.append(Vector3(0.0, 0.72, 0.0))
	var cluster_mesh := _make_highpoly_boulder_cluster_mesh(2.7)
	var cluster_top_y_local := 0.75
	var cluster_face_verts := pr_cluster_lod0.get_faces() if pr_cluster_lod0 != null else cluster_mesh.get_faces()
	for cv in cluster_face_verts:
		if cv.y > cluster_top_y_local:
			cluster_top_y_local = cv.y
	var cliff_wall_mesh := _make_highpoly_cliff_wall_mesh(3.3)
	var slab_mesh := _make_highpoly_rock_ledge_mesh(4.9)
	var spire_mesh := _make_highpoly_crag_spire_mesh(7.3)
	_rock_col_templates = {
		"boulder": _decimate_mesh_faces(pr_boulder_lod0, 10) if pr_boulder_lod0 != null else _make_highpoly_boulder_mesh(1.4, 10, 6).get_faces(),
		"cluster": _decimate_mesh_faces(pr_cluster_lod0, 10) if pr_cluster_lod0 != null else _make_highpoly_boulder_cluster_mesh(2.7, 7, 5).get_faces(),
		"cliff_wall": _decimate_mesh_faces(pr_cliff_lod0, 11) if pr_cliff_lod0 != null else _make_highpoly_cliff_wall_mesh(3.3, 6, 6, 3).get_faces(),
		"slab": _decimate_mesh_faces(pr_slab_lod0, 10) if pr_slab_lod0 != null else _make_highpoly_rock_ledge_mesh(4.9, 6, 4, 4).get_faces(),
		"spire": _make_highpoly_crag_spire_mesh(7.3, 10, 8).get_faces()
	}
	var log_mesh := _make_fallen_log_mesh()
	var kelp_mesh := _make_kelp_cluster_mesh()
	var riverweed_mesh := _make_riverweed_mesh()
	var lily_pad_mesh := _make_lily_pad_mesh()
	var lily_flower_mesh := _make_lily_flower_mesh()
	var sub_stone_mesh := _make_submerged_stone_mesh()

	if terrain.is_real_tatry_map():
		_setup_velicka_nature(terrain, paired_specs, chunk_count, rng, shrub_low_mesh, pr_shrub_lod0, grass_mesh, wildflower_mesh, scree_mesh, boulder_mesh, pr_boulder_lod0, cluster_mesh, pr_cluster_lod0, slab_mesh, pr_slab_lod0, fern_mesh, pr_fern_lod0)
		return

	# Allocate non-paired per-chunk buckets
	var b_snags_a := _empty_buckets(chunk_count)
	var b_snags_b := _empty_buckets(chunk_count)
	var b_shrubs_a := _empty_buckets(chunk_count)
	var b_shrubs_b := _empty_buckets(chunk_count)
	var b_ferns := _empty_buckets(chunk_count)
	var b_grass := _empty_buckets(chunk_count)
	var b_wildflowers := _empty_buckets(chunk_count)
	var b_scree := _empty_buckets(chunk_count)
	var b_reeds := _empty_buckets(chunk_count)
	var b_boulders := _empty_buckets(chunk_count)
	var b_clusters := _empty_buckets(chunk_count)
	var b_cliff_walls := _empty_buckets(chunk_count)
	var b_slabs := _empty_buckets(chunk_count)
	var b_spires := _empty_buckets(chunk_count)
	var b_logs := _empty_buckets(chunk_count)
	var b_kelp := _empty_buckets(chunk_count)
	var b_riverweed := _empty_buckets(chunk_count)
	var b_lily_pads := _empty_buckets(chunk_count)
	var b_lily_flowers := _empty_buckets(chunk_count)
	var b_sub_stones := _empty_buckets(chunk_count)

	# 1. Spruces (4 forms) + Alpine Larches (1 form), ~2,050 total
	var spruce_count := 0
	for _a in range(13000):
		var x := rng.randf_range(-225.0, 225.0)
		var z := rng.randf_range(-225.0, 225.0)
		if _is_clear_zone(x, z) or _near_corridor(x, z, animal_polys):
			continue
		var y := terrain.get_terrain_height(x, z)
		var slope := terrain.get_terrain_slope_deg(x, z)
		if y < TerrainMath.WATER_Y + 1.05 or y > 36.5 or slope > 30.0:
			continue
		if _near_water(terrain, x, z, 2.3):
			continue
		var grove := TerrainMath.fbm(x * 0.022 + 3.1, z * 0.022 - 1.7, 3)
		var variant_idx := 0
		var col := Color.WHITE
		# High / exposed or autumn-gold clusters favor larch & windswept spruce
		if y > 17.0 and (grove > 0.56 or rng.randf() < 0.18):
			variant_idx = 4
			col = Color(0.70, 1.14, 0.56).lerp(Color(0.90, 1.18, 0.60), clampf((grove - 0.35) * 2.1 + rng.randf() * 0.35, 0.0, 1.0))
		else:
			var roll := rng.randf()
			if (y > 25.0 or slope > 21.0) and roll < 0.36:
				variant_idx = 2 # windswept spruce
			elif roll < 0.34:
				variant_idx = 0 # cathedral spire
			elif roll < 0.64:
				variant_idx = 1 # broad drooping spruce
			elif roll < 0.84:
				variant_idx = 3 # dense young sapling
			else:
				variant_idx = 2 # windswept even in mid-valley for silhouette break-up
			if grove < 0.42:
				col = Color(0.54, 0.96, 0.60).lerp(Color(0.68, 1.06, 0.64), rng.randf())
			elif grove > 0.58:
				col = Color(0.66, 1.06, 0.62).lerp(Color(0.80, 1.12, 0.66), rng.randf())
			else:
				col = Color(0.58, 1.00, 0.60).lerp(Color(0.76, 1.08, 0.66), rng.randf())
		var sc := rng.randf_range(0.76, 1.56)
		var sx := sc * rng.randf_range(0.84, 1.18)
		var sy := sc * rng.randf_range(0.82, 1.24)
		var sz := sc * rng.randf_range(0.84, 1.18)
		var lean_mag := 0.055 + clampf((y - 14.0) * 0.002, 0.0, 0.035)
		var sink := 0.16 + (slope / 45.0) * 0.35
		var xf := _make_tree_xform(x, y, z, rng.randf_range(0.0, TAU), sx, sy, sz, rng.randf_range(-lean_mag, lean_mag), rng.randf_range(-lean_mag, lean_mag), sink)
		var base_r := 0.48 if variant_idx == 3 else 0.72
		var col_spec := {"kind": "cyl", "x": x, "z": z, "r": base_r * ((sx + sz) * 0.5), "top_y": y + 8.0 * sy, "hit": "tree", "climbable": false}
		var sp_dict: Dictionary = paired_specs[variant_idx]
		sp_dict["buckets"][_chunk_idx(x, z)].append({"xf": xf, "col": col, "x": x, "z": z, "col_spec": col_spec})
		_record_tree(x, z, float(col_spec["r"]))
		spruce_count += 1
		if spruce_count >= 2050:
			break

	# 2. Ancient Mountain Pines (tall, gnarled, twin-leader, ~420)
	var pine_count := 0
	for _a in range(4800):
		var x := rng.randf_range(-220.0, 220.0)
		var z := rng.randf_range(-220.0, 220.0)
		if _is_clear_zone(x, z) or _near_corridor(x, z, animal_polys):
			continue
		var y := terrain.get_terrain_height(x, z)
		var slope := terrain.get_terrain_slope_deg(x, z)
		if y < TerrainMath.WATER_Y + 1.2 or y > 37.5 or slope > 32.0:
			continue
		if _near_water(terrain, x, z, 2.2):
			continue
		var sc := rng.randf_range(0.84, 1.48)
		var sx := sc * rng.randf_range(0.84, 1.18)
		var sy := sc * rng.randf_range(0.82, 1.24)
		var sz := sc * rng.randf_range(0.84, 1.18)
		var sink := 0.16 + (slope / 45.0) * 0.35
		var xf := _make_tree_xform(x, y, z, rng.randf_range(0.0, TAU), sx, sy, sz, rng.randf_range(-0.075, 0.075), rng.randf_range(-0.075, 0.075), sink)
		var col := Color(0.56, 0.96, 0.60).lerp(Color(0.78, 1.10, 0.66), rng.randf())
		var p_roll := rng.randf()
		var v_idx := 5 if p_roll < 0.36 else (6 if p_roll < 0.72 else 7)
		var col_spec := {"kind": "cyl", "x": x, "z": z, "r": 0.48 * ((sx + sz) * 0.5), "top_y": y + 8.0 * sy, "hit": "tree", "climbable": false}
		var sp_dict: Dictionary = paired_specs[v_idx]
		sp_dict["buckets"][_chunk_idx(x, z)].append({"xf": xf, "col": col, "x": x, "z": z, "col_spec": col_spec})
		_record_tree(x, z, float(col_spec["r"]))
		pine_count += 1
		if pine_count >= 420:
			break

	# 3. Silver Birches (3 variants, ~340) + Broadleaf Green Ash / Alpine Maple (3 variants, ~280)
	var dec_count := 0
	for _a in range(6200):
		var x := rng.randf_range(-215.0, 215.0)
		var z := rng.randf_range(-215.0, 215.0)
		if _is_clear_zone(x, z) or _near_corridor(x, z, animal_polys):
			continue
		var y := terrain.get_terrain_height(x, z)
		var slope := terrain.get_terrain_slope_deg(x, z)
		if y < TerrainMath.WATER_Y + 0.85 or y > 27.5 or slope > 24.0:
			continue
		if _near_water(terrain, x, z, 1.7):
			continue
		var sc := rng.randf_range(0.80, 1.38)
		var sx := sc * rng.randf_range(0.85, 1.20)
		var sy := sc * rng.randf_range(0.82, 1.24)
		var sz := sc * rng.randf_range(0.85, 1.20)
		var sink := 0.14 + (slope / 45.0) * 0.32
		var xf := _make_tree_xform(x, y, z, rng.randf_range(0.0, TAU), sx, sy, sz, rng.randf_range(-0.07, 0.07), rng.randf_range(-0.07, 0.07), sink)
		var grove := TerrainMath.fbm(x * 0.022 + 9.4, z * 0.022 + 5.2, 3)
		var col: Color
		if grove > 0.62:
			col = Color(0.66, 0.88, 0.48).lerp(Color(0.78, 0.90, 0.50), rng.randf() * 0.65)
		elif grove > 0.48 or rng.randf() < 0.28:
			col = Color(0.62, 0.86, 0.48).lerp(Color(0.75, 0.88, 0.50), rng.randf() * 0.5)
		else:
			col = Color(0.54, 0.80, 0.46).lerp(Color(0.72, 0.86, 0.48), rng.randf())
		var pick := rng.randf()
		var v_idx := 8
		if pick < 0.19:
			v_idx = 8 # birch_slender
		elif pick < 0.37:
			v_idx = 9 # birch_forked
		elif pick < 0.55:
			v_idx = 10 # birch_clump
		elif pick < 0.71:
			v_idx = 11 # ash_dome
		elif pick < 0.86:
			v_idx = 12 # ash_spreading
		else:
			v_idx = 13 # ash_leaning
		var base_r := 0.34 if v_idx == 8 else (0.54 if (v_idx == 9 or v_idx == 10) else 0.48)
		var col_spec := {"kind": "cyl", "x": x, "z": z, "r": base_r * ((sx + sz) * 0.5), "top_y": y + 6.5 * sy, "hit": "tree", "climbable": false}
		var sp_dict: Dictionary = paired_specs[v_idx]
		sp_dict["buckets"][_chunk_idx(x, z)].append({"xf": xf, "col": col, "x": x, "z": z, "col_spec": col_spec})
		_record_tree(x, z, float(col_spec["r"]))
		dec_count += 1
		if dec_count >= 620:
			break

	# 4. High-Altitude Twisted Krummholz Pines (2 variants, ~240)
	var krumm_count := 0
	for _a in range(4600):
		var x := rng.randf_range(-215.0, 215.0)
		var z := rng.randf_range(-215.0, 215.0)
		var y := terrain.get_terrain_height(x, z)
		var slope := terrain.get_terrain_slope_deg(x, z)
		if y < 28.5 or y > 47.5 or slope > 36.0:
			continue
		var sc := rng.randf_range(0.74, 1.32)
		var sx := sc * rng.randf_range(0.86, 1.22)
		var sy := sc * rng.randf_range(0.78, 1.18)
		var sz := sc * rng.randf_range(0.86, 1.22)
		var sink := 0.18 + (slope / 45.0) * 0.35
		var xf := _make_tree_xform(x, y, z, rng.randf_range(0.0, TAU), sx, sy, sz, rng.randf_range(-0.085, 0.085), rng.randf_range(-0.085, 0.085), sink)
		var v_idx := 14 if rng.randf() < 0.52 else 15
		var col_spec := {"kind": "cyl", "x": x, "z": z, "r": 0.78 * ((sx + sz) * 0.5), "top_y": y + 2.5 * sy, "hit": "tree", "climbable": false}
		var sp_dict: Dictionary = paired_specs[v_idx]
		sp_dict["buckets"][_chunk_idx(x, z)].append({"xf": xf, "col": Color(0.46, 0.90, 0.52).lerp(Color(0.66, 1.04, 0.58), rng.randf()), "x": x, "z": z, "col_spec": col_spec})
		_record_tree(x, z, float(col_spec["r"]))
		krumm_count += 1
		if krumm_count >= 240:
			break

	# 5. Weathered Deadwood Snags (2 variants, ~100)
	var snag_cnt := 0
	for _a in range(2100):
		var x := rng.randf_range(-215.0, 215.0)
		var z := rng.randf_range(-215.0, 215.0)
		if _is_clear_zone(x, z) or _near_corridor(x, z, animal_polys):
			continue
		var y := terrain.get_terrain_height(x, z)
		var slope := terrain.get_terrain_slope_deg(x, z)
		if y < TerrainMath.WATER_Y + 1.5 or y > 38.5 or slope > 28.0 or _near_water(terrain, x, z, 2.0):
			continue
		var sc := rng.randf_range(0.82, 1.40)
		var sx := sc * rng.randf_range(0.88, 1.15)
		var sy := sc * rng.randf_range(0.84, 1.22)
		var sz := sc * rng.randf_range(0.88, 1.15)
		var sink := 0.15 + (slope / 45.0) * 0.30
		var xf := _make_tree_xform(x, y, z, rng.randf_range(0.0, TAU), sx, sy, sz, rng.randf_range(-0.085, 0.085), rng.randf_range(-0.085, 0.085), sink)
		var col_spec := {"kind": "cyl", "x": x, "z": z, "r": 0.42 * ((sx + sz) * 0.5), "top_y": y + 7.0 * sy, "hit": "tree", "climbable": false}
		_record_tree(x, z, float(col_spec["r"]))
		if rng.randf() < 0.55:
			b_snags_a[_chunk_idx(x, z)].append({"xf": xf, "col": Color(0.68, 0.67, 0.64), "x": x, "z": z, "col_spec": col_spec})
		else:
			b_snags_b[_chunk_idx(x, z)].append({"xf": xf, "col": Color(0.66, 0.65, 0.62), "x": x, "z": z, "col_spec": col_spec})
		snag_cnt += 1
		if snag_cnt >= 100:
			break

	total_tree_count = spruce_count + pine_count + dec_count + krumm_count + snag_cnt

	# 6. Understory Leafy Shrubs (2 variants, ~1,150)
	var shrub_cnt := 0
	for _a in range(6500):
		var x := rng.randf_range(-205.0, 205.0)
		var z := rng.randf_range(-205.0, 205.0)
		if Vector2(x - 28.0, z - 108.0).length() < 9.0 or _near_corridor(x, z, animal_polys, 1.15):
			continue
		var y := terrain.get_terrain_height(x, z)
		if y < TerrainMath.WATER_Y + 0.8 or y > 32.0 or terrain.get_terrain_slope_deg(x, z) > 26.0 or terrain.is_water_at(x, z):
			continue
		var sc := rng.randf_range(0.65, 1.38)
		var xf := Transform3D(Basis().rotated(Vector3.UP, rng.randf_range(0.0, TAU)).scaled(Vector3(sc * rng.randf_range(0.85, 1.22), sc * rng.randf_range(0.82, 1.20), sc * rng.randf_range(0.85, 1.22))), Vector3(x, y - 0.08, z))
		var grove := TerrainMath.fbm(x * 0.025 + 4.1, z * 0.025 + 7.8, 2)
		var col := Color(0.60, 1.08, 0.54).lerp(Color(0.86, 1.16, 0.62), clampf(grove * 0.85 + rng.randf() * 0.25, 0.0, 1.0))
		var is_low := rng.randf() < 0.52
		var col_spec := {"kind": "brush", "x": x, "z": z, "r": (1.05 if is_low else 1.32) * sc, "top_y": y + 1.1 * sc, "hit": "brush", "climbable": true}
		if is_low:
			b_shrubs_a[_chunk_idx(x, z)].append({"xf": xf, "col": col, "x": x, "z": z, "col_spec": col_spec})
		else:
			b_shrubs_b[_chunk_idx(x, z)].append({"xf": xf, "col": col, "x": x, "z": z, "col_spec": col_spec})
		shrub_cnt += 1
		if shrub_cnt >= 1150:
			break

	# 7. Woodland Fern Rosettes (~5,000)
	var fern_cnt := 0
	for _a in range(16000):
		var x := rng.randf_range(-205.0, 205.0)
		var z := rng.randf_range(-205.0, 205.0)
		if Vector2(x - 28.0, z - 108.0).length() < 8.0 or _near_corridor(x, z, animal_polys, 1.15):
			continue
		var y := terrain.get_terrain_height(x, z)
		if y < TerrainMath.WATER_Y + 0.65 or y > 32.0 or terrain.get_terrain_slope_deg(x, z) > 26.0 or terrain.is_water_at(x, z):
			continue
		var sc := rng.randf_range(0.72, 1.48)
		var xf := Transform3D(Basis().rotated(Vector3.UP, rng.randf_range(0.0, TAU)).scaled(Vector3.ONE * sc), Vector3(x, y - 0.06, z))
		var col := Color(0.62, 1.14, 0.56).lerp(Color(0.86, 1.20, 0.64), rng.randf())
		b_ferns[_chunk_idx(x, z)].append({"xf": xf, "col": col, "x": x, "z": z})
		fern_cnt += 1
		if fern_cnt >= 5000:
			break

	# 8. Lakeside & Riverbank Reeds / Sedges (~1,800)
	var reed_cnt := 0
	for _a in range(16000):
		var x := rng.randf_range(-85.0, 95.0)
		var z := rng.randf_range(-35.0, 225.0)
		var y := terrain.get_terrain_height(x, z)
		if y < TerrainMath.WATER_Y - 0.16 or y > TerrainMath.WATER_Y + 0.82:
			continue
		if terrain.get_terrain_slope_deg(x, z) > 22.0:
			continue
		var sc := rng.randf_range(0.75, 1.45)
		var xf := Transform3D(Basis().rotated(Vector3.UP, rng.randf_range(0.0, TAU)).scaled(Vector3.ONE * sc), Vector3(x, y - 0.06, z))
		var col := Color(0.66, 1.12, 0.58).lerp(Color(0.88, 1.18, 0.64), rng.randf())
		b_reeds[_chunk_idx(x, z)].append({"xf": xf, "col": col, "x": x, "z": z})
		reed_cnt += 1
		if reed_cnt >= 1800:
			break

	# 9. Dense Meadow Grass (~36,000)
	var grass_cnt := 0
	for _a in range(54000):
		var x := rng.randf_range(-200.0, 200.0)
		var z := rng.randf_range(-200.0, 200.0)
		if _near_corridor(x, z, animal_polys, 1.05):
			continue
		var y := terrain.get_terrain_height(x, z)
		if y < TerrainMath.WATER_Y + 0.55 or y > 31.0 or terrain.get_terrain_slope_deg(x, z) > 26.0 or terrain.is_water_at(x, z):
			continue
		var sc := rng.randf_range(0.75, 1.45)
		var xf := Transform3D(Basis().rotated(Vector3.UP, rng.randf_range(0.0, TAU)).scaled(Vector3.ONE * sc), Vector3(x, y - 0.05, z))
		var col := Color(0.56, 0.94, 0.46).lerp(Color(0.92, 0.96, 0.52), rng.randf())
		b_grass[_chunk_idx(x, z)].append({"xf": xf, "col": col, "x": x, "z": z})
		grass_cnt += 1
		if grass_cnt >= 36000:
			break

	# 10. Angular Granite Boulders, Talus Scree & River Rapids Stones (~900)
	var bld_cnt := 0
	for _a in range(9500):
		var is_river_stone := (_a % 5 == 0)
		var is_talus := (_a % 3 == 0) and not is_river_stone
		var x := rng.randf_range(-65.0, 75.0) if is_river_stone else (rng.randf_range(-165.0, 155.0) if is_talus else rng.randf_range(-225.0, 225.0))
		var z := rng.randf_range(-28.0, 210.0) if is_river_stone else (rng.randf_range(-145.0, 35.0) if is_talus else rng.randf_range(-225.0, 225.0))
		if Vector2(x - 28.0, z - 108.0).length() < 12.0 or _near_corridor(x, z, animal_polys, 2.0):
			continue
		if z > 55.0 and z < 73.0 and absf(x - TerrainMath.river_center_x(z)) < 16.0:
			continue
		var y := terrain.get_terrain_height(x, z)
		var slope := terrain.get_terrain_slope_deg(x, z)
		if is_river_stone:
			if y < TerrainMath.WATER_Y - 0.75 or y > TerrainMath.WATER_Y + 0.9 or slope > 30.0:
				continue
		elif is_talus:
			if y < 13.5 or y > 54.0 or slope < 16.0 or slope > 37.0 or terrain.is_water_at(x, z):
				continue
		else:
			if y < TerrainMath.WATER_Y + 0.25 or y > 62.0 or slope > 34.0 or terrain.is_water_at(x, z):
				continue
		var s := rng.randf_range(0.55, 1.50) if is_river_stone else rng.randf_range(0.75, 2.35)
		var sink := s * (0.48 + (slope / 45.0) * 0.50)
		var sx := s * rng.randf_range(0.85, 1.45)
		var sy := s * rng.randf_range(0.55, 1.15)
		var sz := s * rng.randf_range(0.85, 1.45)
		var b_rad := maxf(sx, sz) * 0.90
		var b := Basis().rotated(Vector3.UP, rng.randf_range(0.0, TAU)).rotated(Vector3.RIGHT, rng.randf_range(-0.22, 0.22)).scaled(Vector3(sx, sy, sz))
		var xf := Transform3D(b, Vector3(x, y - sink, z))
		var shade := rng.randf_range(0.72, 1.08)
		var cap_p := xf * boulder_top_verts[0]
		for bv in boulder_top_verts:
			var wp: Vector3 = xf * bv
			if wp.y > cap_p.y:
				cap_p = wp
		cap_p.y += 0.025
		var col_spec := {"kind": "cyl", "x": x, "z": z, "r": b_rad, "top_y": cap_p.y, "cap_pos": cap_p, "hit": "rock", "climbable": true}
		b_boulders[_chunk_idx(x, z)].append({"xf": xf, "col": Color(0.76 * shade, 0.80 * shade, 0.86 * shade), "x": x, "z": z, "col_spec": col_spec})
		bld_cnt += 1
		if bld_cnt >= 900:
			break

	# 10b. Interlocking Talus Boulder Clusters (~420)
	var clus_cnt := 0
	for _a in range(6000):
		var x := rng.randf_range(-180.0, 170.0)
		var z := rng.randf_range(-155.0, 65.0)
		if Vector2(x - 28.0, z - 108.0).length() < 12.0 or _near_corridor(x, z, animal_polys, 2.2):
			continue
		if z > 55.0 and z < 73.0 and absf(x - TerrainMath.river_center_x(z)) < 16.0:
			continue
		var y := terrain.get_terrain_height(x, z)
		var slope := terrain.get_terrain_slope_deg(x, z)
		if y < TerrainMath.WATER_Y + 0.6 or y > 58.0 or slope < 12.0 or slope > 36.0 or terrain.is_water_at(x, z):
			continue
		var s := rng.randf_range(0.95, 2.15)
		var sx := s * rng.randf_range(0.9, 1.3)
		var sy := s * rng.randf_range(0.75, 1.15)
		var sz := s * rng.randf_range(0.9, 1.3)
		var c_rad := maxf(sx, sz) * 1.18
		var b := Basis().rotated(Vector3.UP, rng.randf_range(0.0, TAU)).rotated(Vector3.RIGHT, rng.randf_range(-0.18, 0.18)).scaled(Vector3(sx, sy, sz))
		var xf := Transform3D(b, Vector3(x, y - s * 0.42, z))
		var shade := rng.randf_range(0.74, 1.06)
		var col_spec := {"kind": "cyl", "x": x, "z": z, "r": c_rad, "top_y": (y - s * 0.42) + sy * cluster_top_y_local, "hit": "rock", "climbable": true}
		b_clusters[_chunk_idx(x, z)].append({"xf": xf, "col": Color(0.76 * shade, 0.79 * shade, 0.85 * shade), "x": x, "z": z, "col_spec": col_spec})
		clus_cnt += 1
		if clus_cnt >= 420:
			break

	# 11. High-Poly Protruding 3D Granite Cliff Wall Modules (~260)
	var cliff_cnt := 0
	for attempt in range(8400):
		var zone := attempt % 20
		var x: float
		var z: float
		if zone < 6:
			# Ironwall Granite Buttress walls
			x = rng.randf_range(-92.0, -48.0)
			z = rng.randf_range(-46.0, 4.0)
		elif zone < 11:
			# Silverveil Waterfall Gorge walls (flanks outside water chute)
			var side := -1.0 if (attempt % 2 == 0) else 1.0
			x = side * rng.randf_range(11.5, 36.0)
			z = rng.randf_range(-58.0, -16.0)
		else:
			x = rng.randf_range(-195.0, 195.0)
			z = rng.randf_range(-185.0, 20.0)
		if absf(x) < 11.5 and z > -50.0 and z < -18.0:
			continue
		if Vector2(x + 54.0, z + 20.0).length() < 6.5:
			continue
		if _near_corridor(x, z, animal_polys, 2.8):
			continue
		var y := terrain.get_terrain_height(x, z)
		if y < 14.0 or y > 92.0 or terrain.is_water_at(x, z):
			continue
		var slope := terrain.get_terrain_slope_deg(x, z)
		if slope < 26.0 or slope > 72.0:
			continue
		var n := terrain.get_terrain_normal(x, z)
		var fwd := Vector3(n.x, 0.0, n.z)
		if fwd.length_squared() < 0.01:
			fwd = Vector3.FORWARD
		else:
			fwd = fwd.normalized()
		var sw := rng.randf_range(3.2, 6.2)
		var sh := rng.randf_range(3.0, 6.0)
		var sd := rng.randf_range(2.6, 4.8)
		var b := Basis.looking_at(-fwd, Vector3.UP).rotated(fwd, rng.randf_range(-0.18, 0.18)).scaled(Vector3(sw, sh, sd))
		var embed := -fwd * (sd * 0.38)
		var xf := Transform3D(b, Vector3(x + embed.x, y - sh * 0.34, z + embed.z))
		var shade := rng.randf_range(0.78, 1.04)
		var wall_col_xf := xf
		var col_spec := _make_obb_spec(wall_col_xf, 0.90 * sw, 0.60 * sd, xf.origin.y + 1.06 * sh, "cliff", true)
		b_cliff_walls[_chunk_idx(x, z)].append({"xf": xf, "col": Color(0.78 * shade, 0.81 * shade, 0.86 * shade), "x": x, "z": z, "col_spec": col_spec})
		cliff_cnt += 1
		if cliff_cnt >= 260:
			break

	# 11b. Stepped Granite Rock Ledges (~320)
	var slab_cnt := 0
	for attempt in range(6800):
		var in_hero := (attempt % 2 == 0)
		var x := rng.randf_range(-110.0, 46.0) if in_hero else rng.randf_range(-215.0, 215.0)
		var z := rng.randf_range(-155.0, 22.0) if in_hero else rng.randf_range(-195.0, 75.0)
		if absf(x) < 11.5 and z > -50.0 and z < -18.0:
			continue
		if Vector2(x + 54.0, z + 20.0).length() < 6.5:
			continue
		if _near_corridor(x, z, animal_polys, 2.4):
			continue
		var y := terrain.get_terrain_height(x, z)
		if y < 12.0 or y > 82.0 or terrain.is_water_at(x, z):
			continue
		var slope := terrain.get_terrain_slope_deg(x, z)
		if slope < 18.0 or slope > 56.0:
			continue
		var n := terrain.get_terrain_normal(x, z)
		var fwd := Vector3(n.x, 0.0, n.z)
		fwd = Vector3.FORWARD if fwd.length_squared() < 0.01 else fwd.normalized()
		var s := rng.randf_range(1.6, 3.6)
		var sx := s * rng.randf_range(0.9, 1.4)
		var sy := s * rng.randf_range(0.8, 1.3)
		var sz := s * rng.randf_range(0.85, 1.3)
		var b := Basis.looking_at(-fwd, Vector3.UP).scaled(Vector3(sx, sy, sz))
		var xf := Transform3D(b, Vector3(x, y - s * 0.42, z))
		var shade := rng.randf_range(0.76, 1.06)
		var slab_col_xf := Transform3D(xf.basis, xf.origin + fwd * (0.04 * sz))
		var col_spec := _make_obb_spec(slab_col_xf, 1.04 * sx, 0.88 * sz, xf.origin.y + 0.52 * sy, "rock", true)
		b_slabs[_chunk_idx(x, z)].append({"xf": xf, "col": Color(0.76 * shade, 0.80 * shade, 0.86 * shade), "x": x, "z": z, "col_spec": col_spec})
		slab_cnt += 1
		if slab_cnt >= 320:
			break

	# 12. Alpine Ridge Spires & Crag Pinnacles (~220)
	var spire_cnt := 0
	for _a in range(5500):
		var x := rng.randf_range(-210.0, 210.0)
		var z := rng.randf_range(-205.0, 65.0)
		if Vector2(x + 54.0, z + 20.0).length() < 6.5:
			continue
		if _near_corridor(x, z, animal_polys, 2.6):
			continue
		var y := terrain.get_terrain_height(x, z)
		if y < 30.0 or y > 108.0:
			continue
		var slope := terrain.get_terrain_slope_deg(x, z)
		if slope < 18.0 or slope > 58.0:
			continue
		var s := rng.randf_range(2.4, 5.2)
		var sx := s * rng.randf_range(0.78, 1.18)
		var sy := s * rng.randf_range(1.25, 1.95)
		var sz := s * rng.randf_range(0.78, 1.18)
		var b := Basis().rotated(Vector3.UP, rng.randf_range(0.0, TAU)).rotated(Vector3.FORWARD, rng.randf_range(-0.18, 0.18)).scaled(Vector3(sx, sy, sz))
		var xf := Transform3D(b, Vector3(x, y - s * 0.72, z))
		var shade := rng.randf_range(0.78, 1.08)
		var col_spec := {"kind": "cyl", "x": x, "z": z, "r": maxf(sx, sz) * 1.12, "top_y": xf.origin.y + sy * 1.85, "hit": "cliff", "climbable": false}
		b_spires[_chunk_idx(x, z)].append({"xf": xf, "col": Color(0.56 * shade, 0.57 * shade, 0.59 * shade), "x": x, "z": z, "col_spec": col_spec})
		spire_cnt += 1
		if spire_cnt >= 220:
			break

	# 13. Mossy Fallen Logs (~130)
	var log_cnt := 0
	for _a in range(1600):
		var x := rng.randf_range(-195.0, 195.0)
		var z := rng.randf_range(-195.0, 195.0)
		if _is_clear_zone(x, z) or _near_corridor(x, z, animal_polys):
			continue
		var y := terrain.get_terrain_height(x, z)
		if y < TerrainMath.WATER_Y + 1.5 or y > 30.0 or terrain.get_terrain_slope_deg(x, z) > 16.0 or terrain.is_water_at(x, z):
			continue
		var n := terrain.get_terrain_normal(x, z)
		var yaw := rng.randf_range(0.0, TAU)
		var right := Vector3(cos(yaw), 0.0, sin(yaw)).cross(n).normalized()
		var fwd := n.cross(right).normalized()
		var l_sc := rng.randf_range(0.8, 1.3)
		var b := Basis(right, n, fwd).scaled(Vector3.ONE * l_sc)
		var xf := Transform3D(b, Vector3(x, y + 0.14, z))
		var col_spec := _make_obb_spec(xf, 0.30 * l_sc, 2.25 * l_sc, y + 0.46 * l_sc, "log", true)
		b_logs[_chunk_idx(x, z)].append({"xf": xf, "col": Color(0.45, 0.36, 0.25), "x": x, "z": z, "col_spec": col_spec})
		log_cnt += 1
		if log_cnt >= 130:
			break

	# 14. Submerged Lake Kelp & Pondweed Clumps (~900) + Upper Tarn
	for _a in range(11000):
		var in_tarn := (_a % 9 == 0)
		var x := rng.randf_range(-20.0, 20.0) if in_tarn else rng.randf_range(-56.0, 56.0)
		var z := rng.randf_range(-88.0, -48.0) if in_tarn else rng.randf_range(-22.0, 44.0)
		var wd := terrain.get_water_depth(x, z)
		if wd < 0.55 or terrain.get_terrain_slope_deg(x, z) > 28.0:
			continue
		var y := terrain.get_terrain_height(x, z)
		var max_sy := maxf(0.24, wd - 0.30)
		var sy := clampf(rng.randf_range(0.45, minf(2.15, max_sy)), 0.24, max_sy)
		if y + sy > terrain.get_water_surface_y(x, z) - 0.18:
			aquatic_poked_above_count += 1
		var sxz := rng.randf_range(0.68, 1.38)
		var xf := Transform3D(Basis().rotated(Vector3.UP, rng.randf_range(0.0, TAU)).scaled(Vector3(sxz, sy, sxz)), Vector3(x, y - 0.04, z))
		var tone := rng.randf()
		var col := Color(0.24, 0.52, 0.25).lerp(Color(0.42, 0.46, 0.18), tone)
		b_kelp[_chunk_idx(x, z)].append({"xf": xf, "col": col, "x": x, "z": z})
		aquatic_kelp_count += 1
		if aquatic_kelp_count >= 900:
			break

	# 15. Riverbed & Shallows Flowing Weed Tufts (~1,100)
	for _a in range(11000):
		var in_river := (_a % 4 != 0)
		var x: float
		var z: float
		if in_river:
			z = rng.randf_range(20.0, 224.0)
			var hw := TerrainMath.river_half_width(z) * 0.94
			x = TerrainMath.river_center_x(z) + rng.randf_range(-hw, hw)
		else:
			x = rng.randf_range(-56.0, 56.0)
			z = rng.randf_range(-20.0, 42.0)
		var wd := terrain.get_water_depth(x, z)
		if wd < 0.22 or wd > 2.8 or terrain.get_terrain_slope_deg(x, z) > 28.0:
			continue
		var y := terrain.get_terrain_height(x, z)
		var max_sy := maxf(0.20, wd - 0.16)
		var sy := clampf(rng.randf_range(0.28, minf(1.25, max_sy)), 0.20, max_sy)
		var sxz := rng.randf_range(0.75, 1.45)
		var xf := Transform3D(Basis().rotated(Vector3.UP, rng.randf_range(0.0, TAU)).scaled(Vector3(sxz, sy, sxz)), Vector3(x, y - 0.04, z))
		var col := Color(0.22, 0.56, 0.28).lerp(Color(0.46, 0.52, 0.20), rng.randf())
		b_riverweed[_chunk_idx(x, z)].append({"xf": xf, "col": col, "x": x, "z": z})
		aquatic_weed_count += 1
		if aquatic_weed_count >= 1100:
			break

	# 16. Sheltered Water-Lily Pads (~340) & Blossoms (~95)
	for _a in range(7200):
		var in_tarn := (_a % 8 == 0)
		var x := rng.randf_range(-20.0, 20.0) if in_tarn else rng.randf_range(-54.0, 54.0)
		var z := rng.randf_range(-88.0, -48.0) if in_tarn else rng.randf_range(-20.0, 34.0)
		if not in_tarn and z > 18.0 and absf(x - TerrainMath.river_center_x(z)) < TerrainMath.river_half_width(z) * 1.1:
			continue
		var wd := terrain.get_water_depth(x, z)
		if wd < 0.36 or wd > 3.1:
			continue
		# Cluster lilies organically into calm shoreline drifts
		if TerrainMath.fbm(x * 0.14 + 4.2, z * 0.14 - 2.1, 2) < 0.42:
			continue
		var wy := terrain.get_water_surface_y(x, z)
		var sc := rng.randf_range(0.72, 1.45)
		var yaw := rng.randf_range(0.0, TAU)
		var xf := Transform3D(Basis().rotated(Vector3.UP, yaw).scaled(Vector3(sc, sc, sc)), Vector3(x, wy + 0.028, z))
		var pad_col := Color(0.26, 0.56, 0.24).lerp(Color(0.40, 0.62, 0.28), rng.randf())
		var c_idx := _chunk_idx(x, z)
		b_lily_pads[c_idx].append({"xf": xf, "col": pad_col, "x": x, "z": z})
		aquatic_lily_count += 1
		if aquatic_flower_count < 110 and rng.randf() < 0.30:
			var f_sc := sc * rng.randf_range(0.85, 1.18)
			var f_xf := Transform3D(Basis().rotated(Vector3.UP, yaw + rng.randf_range(-0.6, 0.6)).scaled(Vector3.ONE * f_sc), Vector3(x, wy + 0.036, z))
			var petal_col := Color(1.0, 0.96, 0.94) if rng.randf() < 0.68 else Color(1.0, 0.78, 0.86)
			b_lily_flowers[c_idx].append({"xf": f_xf, "col": petal_col, "x": x, "z": z})
			aquatic_flower_count += 1
			if not in_tarn and sample_lily_pos == Vector3.ZERO:
				sample_lily_pos = Vector3(x, wy, z)
		if aquatic_lily_count >= 340:
			break

	# 17. Submerged Algae-Tinted Riverbed Cobbles & Stones (~380)
	for _a in range(6000):
		var in_river := (_a % 3 != 0)
		var z := rng.randf_range(20.0, 220.0) if in_river else rng.randf_range(-20.0, 42.0)
		var x := (TerrainMath.river_center_x(z) + rng.randf_range(-TerrainMath.river_half_width(z) * 0.92, TerrainMath.river_half_width(z) * 0.92)) if in_river else rng.randf_range(-52.0, 52.0)
		var wd := terrain.get_water_depth(x, z)
		if wd < 0.24 or wd > 3.5 or terrain.get_terrain_slope_deg(x, z) > 26.0:
			continue
		var y := terrain.get_terrain_height(x, z)
		var s := rng.randf_range(0.32, 0.92)
		var sy := minf(s * rng.randf_range(0.45, 0.72), maxf(0.14, wd - 0.14))
		var xf := Transform3D(Basis().rotated(Vector3.UP, rng.randf_range(0.0, TAU)).scaled(Vector3(s * rng.randf_range(0.9, 1.35), sy, s * rng.randf_range(0.9, 1.35))), Vector3(x, y - sy * 0.32, z))
		var shade := rng.randf_range(0.74, 1.05)
		var col := Color(0.32 * shade, 0.39 * shade, 0.31 * shade)
		b_sub_stones[_chunk_idx(x, z)].append({"xf": xf, "col": col, "x": x, "z": z})
		aquatic_stone_count += 1
		if aquatic_stone_count >= 380:
			break

	# Post-pass with isolated RNG stream so Steps 1-17 rock/cliff placements remain deterministic
	var rng_extra := RandomNumberGenerator.new()
	rng_extra.seed = 88421

	# Extra valley meadow & trail-verge grass tufts (+20,000 -> ~56,000 total)
	var extra_grass := 0
	for _a in range(36000):
		var x := rng_extra.randf_range(-145.0, 145.0)
		var z := rng_extra.randf_range(-55.0, 165.0)
		if _near_corridor(x, z, animal_polys, 1.05):
			continue
		var y := terrain.get_terrain_height(x, z)
		if y < TerrainMath.WATER_Y + 0.55 or y > 28.0 or terrain.get_terrain_slope_deg(x, z) > 24.0 or terrain.is_water_at(x, z):
			continue
		var sc := rng_extra.randf_range(0.84, 1.62)
		var xf := Transform3D(Basis().rotated(Vector3.UP, rng_extra.randf_range(0.0, TAU)).scaled(Vector3.ONE * sc), Vector3(x, y - 0.05, z))
		var col := Color(0.58, 0.96, 0.46).lerp(Color(0.94, 0.98, 0.52), rng_extra.randf())
		b_grass[_chunk_idx(x, z)].append({"xf": xf, "col": col, "x": x, "z": z})
		extra_grass += 1
		if extra_grass >= 20000:
			break

	# 18. Alpine Wildflowers (9,000 clustered poppy, buttercup, chamomile, cornflower & clover drifts)
	var flower_palettes := [
		Color(0.86, 0.22, 0.16), # Scarlet field poppy
		Color(0.96, 0.78, 0.16), # Golden buttercup / arnica
		Color(0.96, 0.95, 0.88), # White chamomile / daisy
		Color(0.42, 0.44, 0.92), # Cornflower / lupine
		Color(0.84, 0.46, 0.68)  # Wild clover rose
	]
	var wf_cnt := 0
	for _a in range(36000):
		var x := rng_extra.randf_range(-175.0, 175.0)
		var z := rng_extra.randf_range(-165.0, 175.0)
		if _near_corridor(x, z, animal_polys, 1.0):
			continue
		if TerrainMath.fbm(x * 0.065 + 2.1, z * 0.065 - 3.4, 2) < 0.43:
			continue
		var y := terrain.get_terrain_height(x, z)
		if y < TerrainMath.WATER_Y + 0.75 or y > 33.0 or terrain.get_terrain_slope_deg(x, z) > 25.0 or terrain.is_water_at(x, z):
			continue
		var sc := rng_extra.randf_range(0.80, 1.44)
		var xf := Transform3D(Basis().rotated(Vector3.UP, rng_extra.randf_range(0.0, TAU)).scaled(Vector3.ONE * sc), Vector3(x, y - 0.04, z))
		var fcol: Color = flower_palettes[rng_extra.randi() % flower_palettes.size()]
		b_wildflowers[_chunk_idx(x, z)].append({"xf": xf, "col": fcol, "x": x, "z": z})
		wf_cnt += 1
		if wf_cnt >= 9000:
			break

	# 19. Talus Scree Pebbles & Slope Stones (7,500)
	var scree_cnt := 0
	for _a in range(22000):
		var x := rng_extra.randf_range(-205.0, 205.0)
		var z := rng_extra.randf_range(-205.0, 195.0)
		if _is_clear_zone(x, z) or _near_corridor(x, z, animal_polys, 1.2):
			continue
		var y := terrain.get_terrain_height(x, z)
		var slope := terrain.get_terrain_slope_deg(x, z)
		if y < TerrainMath.WATER_Y + 0.1 or y > 62.0 or slope < 12.0 or slope > 42.0 or terrain.is_water_at(x, z):
			continue
		var sc := rng_extra.randf_range(0.14, 0.42)
		var xf := Transform3D(Basis().rotated(Vector3.UP, rng_extra.randf_range(0.0, TAU)).rotated(Vector3.RIGHT, rng_extra.randf_range(-0.3, 0.3)).scaled(Vector3(sc * rng_extra.randf_range(0.9, 1.5), sc * rng_extra.randf_range(0.5, 0.9), sc * rng_extra.randf_range(0.9, 1.5))), Vector3(x, y - sc * 0.25, z))
		var shade := rng_extra.randf_range(0.50, 0.78)
		b_scree[_chunk_idx(x, z)].append({"xf": xf, "col": Color(minf(1.0, shade * 1.22), minf(1.0, shade * 1.25), minf(1.0, shade * 1.30)), "x": x, "z": z})
		scree_cnt += 1
		if scree_cnt >= 7500:
			break

	_prune_caves_and_monuments(paired_specs, [b_snags_a, b_snags_b, b_shrubs_a, b_shrubs_b, b_ferns, b_grass, b_wildflowers, b_scree, b_boulders, b_clusters, b_slabs, b_cliff_walls, b_spires, b_logs], caves)

	# Outer Country Biome Pass ([-715..+715] outside central [-212..+212])
	var rng_outer := RandomNumberGenerator.new()
	rng_outer.seed = 99103
	var o_spruce := 0
	for _a in range(26000):
		var x := rng_outer.randf_range(-715.0, 715.0)
		var z := rng_outer.randf_range(-715.0, 715.0)
		if absf(x) < 212.0 and absf(z) < 212.0:
			continue
		if _near_corridor(x, z, animal_polys, 2.8) or _is_outer_clear(x, z, caves):
			continue
		var y := terrain.get_terrain_height(x, z)
		var slope := terrain.get_terrain_slope_deg(x, z)
		if y < TerrainMath.WATER_Y + 1.0 or y > 38.5 or slope > 31.0 or _near_water(terrain, x, z, 2.2):
			continue
		var is_larch := (x > 165.0 and rng_outer.randf() < 0.45) or (y > 20.0 and rng_outer.randf() < 0.25)
		var v_idx := 4 if is_larch else (0 if rng_outer.randf() < 0.4 else (1 if rng_outer.randf() < 0.7 else 2))
		var sc := rng_outer.randf_range(0.80, 1.54)
		var sx := sc * rng_outer.randf_range(0.86, 1.16)
		var sy := sc * rng_outer.randf_range(0.84, 1.22)
		var sz := sc * rng_outer.randf_range(0.86, 1.16)
		var xf := _make_tree_xform(x, y, z, rng_outer.randf_range(0.0, TAU), sx, sy, sz, rng_outer.randf_range(-0.06, 0.06), rng_outer.randf_range(-0.06, 0.06), 0.18)
		var col := Color(0.70, 1.14, 0.56).lerp(Color(0.90, 1.18, 0.60), rng_outer.randf()) if is_larch else Color(0.54, 0.96, 0.60).lerp(Color(0.78, 1.10, 0.66), rng_outer.randf())
		var col_spec := {"kind": "cyl", "x": x, "z": z, "r": 0.72 * ((sx + sz) * 0.5), "top_y": y + 8.0 * sy, "hit": "tree", "climbable": false}
		(paired_specs[v_idx]["buckets"] as Array)[_chunk_idx(x, z)].append({"xf": xf, "col": col, "x": x, "z": z, "col_spec": col_spec})
		_record_tree(x, z, float(col_spec["r"]))
		o_spruce += 1
		if o_spruce >= 2800:
			break

	var o_dec := 0
	for _a in range(10500):
		var x := rng_outer.randf_range(-710.0, 710.0)
		var z := rng_outer.randf_range(-710.0, 710.0)
		if (absf(x) < 212.0 and absf(z) < 212.0) or _near_corridor(x, z, animal_polys, 2.8) or _is_outer_clear(x, z, caves):
			continue
		var y := terrain.get_terrain_height(x, z)
		var slope := terrain.get_terrain_slope_deg(x, z)
		if y < TerrainMath.WATER_Y + 0.9 or y > 31.0 or slope > 26.0 or _near_water(terrain, x, z, 1.8):
			continue
		var sc := rng_outer.randf_range(0.82, 1.42)
		var xf := _make_tree_xform(x, y, z, rng_outer.randf_range(0.0, TAU), sc, sc, sc, rng_outer.randf_range(-0.06, 0.06), rng_outer.randf_range(-0.06, 0.06), 0.16)
		var v_idx: int = [5, 6, 8, 9, 11][rng_outer.randi() % 5]
		var col := Color(0.64, 1.12, 0.54).lerp(Color(0.94, 1.18, 0.62), rng_outer.randf())
		var col_spec := {"kind": "cyl", "x": x, "z": z, "r": 0.48 * sc, "top_y": y + 7.2 * sc, "hit": "tree", "climbable": false}
		(paired_specs[v_idx]["buckets"] as Array)[_chunk_idx(x, z)].append({"xf": xf, "col": col, "x": x, "z": z, "col_spec": col_spec})
		_record_tree(x, z, float(col_spec["r"]))
		o_dec += 1
		if o_dec >= 900:
			break

	var o_krumm := 0
	for _a in range(8500):
		var x := rng_outer.randf_range(-705.0, 705.0)
		var z := rng_outer.randf_range(-705.0, 705.0)
		if (absf(x) < 212.0 and absf(z) < 212.0) or _is_outer_clear(x, z, caves):
			continue
		var y := terrain.get_terrain_height(x, z)
		if y < 29.0 or y > 52.0 or terrain.get_terrain_slope_deg(x, z) > 36.0:
			continue
		var sc := rng_outer.randf_range(0.75, 1.30)
		var xf := _make_tree_xform(x, y, z, rng_outer.randf_range(0.0, TAU), sc, sc, sc, rng_outer.randf_range(-0.08, 0.08), rng_outer.randf_range(-0.08, 0.08), 0.18)
		var v_idx := 14 if rng_outer.randf() < 0.5 else 15
		var col_spec := {"kind": "cyl", "x": x, "z": z, "r": 0.76 * sc, "top_y": y + 2.5 * sc, "hit": "tree", "climbable": false}
		(paired_specs[v_idx]["buckets"] as Array)[_chunk_idx(x, z)].append({"xf": xf, "col": Color(0.48, 0.92, 0.54), "x": x, "z": z, "col_spec": col_spec})
		_record_tree(x, z, float(col_spec["r"]))
		o_krumm += 1
		if o_krumm >= 550:
			break

	var o_grass := 0
	for _a in range(40000):
		var x := rng_outer.randf_range(-710.0, 710.0)
		var z := rng_outer.randf_range(-710.0, 710.0)
		if (absf(x) < 200.0 and absf(z) < 200.0) or _near_corridor(x, z, animal_polys, 1.05) or _is_outer_clear(x, z, caves):
			continue
		var y := terrain.get_terrain_height(x, z)
		if y < TerrainMath.WATER_Y + 0.55 or y > 33.0 or terrain.get_terrain_slope_deg(x, z) > 26.0 or terrain.is_water_at(x, z):
			continue
		var sc := rng_outer.randf_range(0.78, 1.45)
		b_grass[_chunk_idx(x, z)].append({"xf": Transform3D(Basis().rotated(Vector3.UP, rng_outer.randf_range(0.0, TAU)).scaled(Vector3.ONE * sc), Vector3(x, y - 0.05, z)), "col": Color(0.62, 1.16, 0.54).lerp(Color(0.92, 1.24, 0.62), rng_outer.randf()), "x": x, "z": z})
		o_grass += 1
		if o_grass >= 24000:
			break

	var o_flw := 0
	for _a in range(16000):
		var x := rng_outer.randf_range(-705.0, 705.0)
		var z := rng_outer.randf_range(-705.0, 705.0)
		if (absf(x) < 175.0 and absf(z) < 175.0) or _is_outer_clear(x, z, caves):
			continue
		var y := terrain.get_terrain_height(x, z)
		if y < TerrainMath.WATER_Y + 0.75 or y > 34.0 or terrain.get_terrain_slope_deg(x, z) > 25.0 or terrain.is_water_at(x, z):
			continue
		var sc := rng_outer.randf_range(0.78, 1.40)
		var fcol: Color = flower_palettes[rng_outer.randi() % flower_palettes.size()]
		b_wildflowers[_chunk_idx(x, z)].append({"xf": Transform3D(Basis().rotated(Vector3.UP, rng_outer.randf_range(0.0, TAU)).scaled(Vector3.ONE * sc), Vector3(x, y - 0.04, z)), "col": fcol, "x": x, "z": z})
		o_flw += 1
		if o_flw >= 6500:
			break

	var o_shrub := 0
	for _a in range(6500):
		var x := rng_outer.randf_range(-705.0, 705.0)
		var z := rng_outer.randf_range(-705.0, 705.0)
		if (absf(x) < 205.0 and absf(z) < 205.0) or _is_outer_clear(x, z, caves):
			continue
		var y := terrain.get_terrain_height(x, z)
		if y < TerrainMath.WATER_Y + 0.8 or y > 34.0 or terrain.get_terrain_slope_deg(x, z) > 26.0 or terrain.is_water_at(x, z):
			continue
		var sc := rng_outer.randf_range(0.68, 1.38)
		var xf := Transform3D(Basis().rotated(Vector3.UP, rng_outer.randf_range(0.0, TAU)).scaled(Vector3.ONE * sc), Vector3(x, y - 0.08, z))
		var col_spec := {"kind": "brush", "x": x, "z": z, "r": 1.15 * sc, "top_y": y + 1.1 * sc, "hit": "brush", "climbable": true}
		(b_shrubs_a if (o_shrub % 2 == 0) else b_shrubs_b)[_chunk_idx(x, z)].append({"xf": xf, "col": Color(0.66, 1.10, 0.58), "x": x, "z": z, "col_spec": col_spec})
		o_shrub += 1
		if o_shrub >= 950:
			break

	var o_fern := 0
	for _a in range(12500):
		var x := rng_outer.randf_range(-705.0, 705.0)
		var z := rng_outer.randf_range(-705.0, 705.0)
		if (absf(x) < 205.0 and absf(z) < 205.0) or _is_outer_clear(x, z, caves):
			continue
		var y := terrain.get_terrain_height(x, z)
		if y < TerrainMath.WATER_Y + 0.7 or y > 32.0 or terrain.get_terrain_slope_deg(x, z) > 26.0 or terrain.is_water_at(x, z):
			continue
		var sc := rng_outer.randf_range(0.75, 1.45)
		b_ferns[_chunk_idx(x, z)].append({"xf": Transform3D(Basis().rotated(Vector3.UP, rng_outer.randf_range(0.0, TAU)).scaled(Vector3.ONE * sc), Vector3(x, y - 0.06, z)), "col": Color(0.68, 1.14, 0.58), "x": x, "z": z})
		o_fern += 1
		if o_fern >= 3000:
			break

	var o_scree := 0
	for _a in range(18000):
		var x := rng_outer.randf_range(-710.0, 710.0)
		var z := rng_outer.randf_range(-710.0, 710.0)
		if (absf(x) < 205.0 and absf(z) < 195.0) or _is_outer_clear(x, z, caves):
			continue
		var y := terrain.get_terrain_height(x, z)
		var slope := terrain.get_terrain_slope_deg(x, z)
		if y < TerrainMath.WATER_Y + 0.2 or y > 82.0 or slope < 12.0 or slope > 45.0 or terrain.is_water_at(x, z):
			continue
		var sc := rng_outer.randf_range(0.15, 0.45)
		var xf := Transform3D(Basis().rotated(Vector3.UP, rng_outer.randf_range(0.0, TAU)).scaled(Vector3(sc * 1.2, sc * 0.7, sc * 1.2)), Vector3(x, y - sc * 0.25, z))
		var shade := rng_outer.randf_range(0.50, 0.78)
		b_scree[_chunk_idx(x, z)].append({"xf": xf, "col": Color(minf(1.0, shade * 1.22), minf(1.0, shade * 1.25), minf(1.0, shade * 1.30)), "x": x, "z": z})
		o_scree += 1
		if o_scree >= 6500:
			break

	var o_bld := 0
	for _a in range(11000):
		var x := rng_outer.randf_range(-715.0, 715.0)
		var z := rng_outer.randf_range(-715.0, 715.0)
		if (absf(x) < 225.0 and absf(z) < 225.0) or _near_corridor(x, z, animal_polys, 2.2) or _is_outer_clear(x, z, caves):
			continue
		var y := terrain.get_terrain_height(x, z)
		var slope := terrain.get_terrain_slope_deg(x, z)
		if y < TerrainMath.WATER_Y + 0.3 or y > 82.0 or slope > 35.0 or terrain.is_water_at(x, z):
			continue
		var s := rng_outer.randf_range(0.85, 2.40)
		var xf := Transform3D(Basis().rotated(Vector3.UP, rng_outer.randf_range(0.0, TAU)).scaled(Vector3(s, s * 0.85, s)), Vector3(x, y - s * 0.45, z))
		var shade := rng_outer.randf_range(0.74, 1.06)
		var cap_p := xf * boulder_top_verts[0]
		for bv in boulder_top_verts:
			var wp: Vector3 = xf * bv
			if wp.y > cap_p.y:
				cap_p = wp
		cap_p.y += 0.025
		var col_spec := {"kind": "cyl", "x": x, "z": z, "r": s * 0.90, "top_y": cap_p.y, "cap_pos": cap_p, "hit": "rock", "climbable": true}
		b_boulders[_chunk_idx(x, z)].append({"xf": xf, "col": Color(0.76 * shade, 0.80 * shade, 0.86 * shade), "x": x, "z": z, "col_spec": col_spec})
		o_bld += 1
		if o_bld >= 1000:
			break

	var o_reed := 0
	for _a in range(7500):
		var in_delta := (_a % 3 != 0)
		var x := rng_outer.randf_range(-75.0, 95.0) if in_delta else rng_outer.randf_range(175.0, 295.0)
		var z := rng_outer.randf_range(220.0, 705.0) if in_delta else rng_outer.randf_range(-280.0, -170.0)
		var y := terrain.get_terrain_height(x, z)
		var wy := terrain.get_water_surface_y(x, z)
		if y < wy - 0.18 or y > wy + 0.80 or terrain.get_terrain_slope_deg(x, z) > 22.0:
			continue
		var sc := rng_outer.randf_range(0.75, 1.45)
		b_reeds[_chunk_idx(x, z)].append({"xf": Transform3D(Basis().rotated(Vector3.UP, rng_outer.randf_range(0.0, TAU)).scaled(Vector3.ONE * sc), Vector3(x, y - 0.06, z)), "col": Color(0.70, 1.14, 0.60), "x": x, "z": z})
		o_reed += 1
		if o_reed >= 750:
			break

	# Isolated Tatras / Dolomites / Alps Lush Greenery & Kosodrevina Expansion Pass
	var rng_tatry_green := RandomNumberGenerator.new()
	rng_tatry_green.seed = 202607

	# A) High/Low Tatras Kosodrevina (Pinus mugo dwarf mountain pine) cushions (~850)
	var koso_cnt := 0
	for _a in range(10500):
		var x := rng_tatry_green.randf_range(-705.0, 705.0)
		var z := rng_tatry_green.randf_range(-705.0, 705.0)
		if _is_clear_zone(x, z) or _is_outer_clear(x, z, caves) or _near_corridor(x, z, animal_polys, 3.0):
			continue
		if caves != null and caves.is_near_portal(x, z, 18.0):
			continue
		if _near_water(terrain, x, z, 2.2):
			continue
		var y := terrain.get_terrain_height(x, z)
		var slope := terrain.get_terrain_slope_deg(x, z)
		if y < 21.5 or y > 48.0 or slope > 38.0:
			continue
		if TerrainMath.fbm(x * 0.036 + 1.9, z * 0.036 - 2.7, 3) <= 0.43:
			continue
		var sc := rng_tatry_green.randf_range(0.85, 1.38)
		var sx := sc * rng_tatry_green.randf_range(1.25, 1.65)
		var sy := sc * rng_tatry_green.randf_range(0.55, 0.82)
		var sz := sc * rng_tatry_green.randf_range(1.25, 1.65)
		var sink := 0.16 + (slope / 45.0) * 0.30
		var xf := _make_tree_xform(x, y, z, rng_tatry_green.randf_range(0.0, TAU), sx, sy, sz, rng_tatry_green.randf_range(-0.07, 0.07), rng_tatry_green.randf_range(-0.07, 0.07), sink)
		var v_idx := 14 if rng_tatry_green.randf() < 0.54 else 15
		var col_spec := {"kind": "cyl", "x": x, "z": z, "r": 0.78 * ((sx + sz) * 0.5), "top_y": y + 2.4 * sy, "hit": "tree", "climbable": false}
		var col := Color(0.42, 0.88, 0.48).lerp(Color(0.62, 1.04, 0.56), rng_tatry_green.randf())
		(paired_specs[v_idx]["buckets"] as Array)[_chunk_idx(x, z)].append({"xf": xf, "col": col, "x": x, "z": z, "col_spec": col_spec})
		_record_tree(x, z, float(col_spec["r"]))
		koso_cnt += 1
		if koso_cnt >= 850:
			break

	# B) Dense Carpathian/Alpine Norway Spruces (~800)
	var extra_spruce_cnt := 0
	for _a in range(9500):
		var x := rng_tatry_green.randf_range(-705.0, 705.0)
		var z := rng_tatry_green.randf_range(-705.0, 705.0)
		if _is_clear_zone(x, z) or _is_outer_clear(x, z, caves) or _near_corridor(x, z, animal_polys, 3.0):
			continue
		if caves != null and caves.is_near_portal(x, z, 18.0):
			continue
		if _near_water(terrain, x, z, 2.2):
			continue
		var y := terrain.get_terrain_height(x, z)
		var slope := terrain.get_terrain_slope_deg(x, z)
		if y < TerrainMath.WATER_Y + 1.3 or y > 35.5 or slope > 30.0:
			continue
		var sc := rng_tatry_green.randf_range(0.78, 1.50)
		var sx := sc * rng_tatry_green.randf_range(0.86, 1.16)
		var sy := sc * rng_tatry_green.randf_range(0.84, 1.24)
		var sz := sc * rng_tatry_green.randf_range(0.86, 1.16)
		var sink := 0.16 + (slope / 45.0) * 0.32
		var xf := _make_tree_xform(x, y, z, rng_tatry_green.randf_range(0.0, TAU), sx, sy, sz, rng_tatry_green.randf_range(-0.055, 0.055), rng_tatry_green.randf_range(-0.055, 0.055), sink)
		var r_s := rng_tatry_green.randf()
		var v_idx := 0 if r_s < 0.34 else (1 if r_s < 0.64 else (2 if r_s < 0.84 else 3))
		var base_r := 0.48 if v_idx == 3 else 0.72
		var col_spec := {"kind": "cyl", "x": x, "z": z, "r": base_r * ((sx + sz) * 0.5), "top_y": y + 8.0 * sy, "hit": "tree", "climbable": false}
		var col := Color(0.50, 0.94, 0.58).lerp(Color(0.76, 1.10, 0.66), rng_tatry_green.randf())
		(paired_specs[v_idx]["buckets"] as Array)[_chunk_idx(x, z)].append({"xf": xf, "col": col, "x": x, "z": z, "col_spec": col_spec})
		_record_tree(x, z, float(col_spec["r"]))
		extra_spruce_cnt += 1
		if extra_spruce_cnt >= 800:
			break

	# C) Lush Alpine Meadow & Subalpine Pasture Grass (~26,000 up to y=40m hoľné lúky)
	var extra_alpine_grass := 0
	for _a in range(44000):
		var in_core := (_a % 7 != 0)
		var x := rng_tatry_green.randf_range(-190.0, 190.0) if in_core else rng_tatry_green.randf_range(-705.0, 705.0)
		var z := rng_tatry_green.randf_range(-190.0, 190.0) if in_core else rng_tatry_green.randf_range(-705.0, 705.0)
		if _near_corridor(x, z, animal_polys, 1.15) or _is_outer_clear(x, z, caves):
			continue
		if caves != null and caves.is_near_portal(x, z, 18.0):
			continue
		var y := terrain.get_terrain_height(x, z)
		if y < TerrainMath.WATER_Y + 0.55 or y > 40.0 or terrain.get_terrain_slope_deg(x, z) > 30.0 or terrain.is_water_at(x, z):
			continue
		var sc := rng_tatry_green.randf_range(0.76, 1.26)
		var xf := Transform3D(Basis().rotated(Vector3.UP, rng_tatry_green.randf_range(0.0, TAU)).scaled(Vector3.ONE * sc), Vector3(x, y - 0.05, z))
		var col := Color(0.60, 1.16, 0.52).lerp(Color(0.92, 1.24, 0.62), rng_tatry_green.randf())
		b_grass[_chunk_idx(x, z)].append({"xf": xf, "col": col, "x": x, "z": z})
		extra_alpine_grass += 1
		if extra_alpine_grass >= 26000:
			break

	# D) Extra Lush Woodland Ferns (~1,000), Emerald Shrubs (~450), and Alps/Tatry Wildflowers (~2,200)
	var extra_fern_cnt := 0
	for _a in range(3500):
		var x := rng_tatry_green.randf_range(-240.0, 240.0)
		var z := rng_tatry_green.randf_range(-240.0, 240.0)
		if _is_clear_zone(x, z) or _is_outer_clear(x, z, caves) or _near_corridor(x, z, animal_polys, 1.25):
			continue
		if caves != null and caves.is_near_portal(x, z, 18.0):
			continue
		var y := terrain.get_terrain_height(x, z)
		if y < TerrainMath.WATER_Y + 0.65 or y > 34.0 or terrain.get_terrain_slope_deg(x, z) > 27.0 or terrain.is_water_at(x, z):
			continue
		var sc := rng_tatry_green.randf_range(0.80, 1.52)
		var col := Color(0.58, 1.12, 0.54).lerp(Color(0.84, 1.20, 0.62), rng_tatry_green.randf())
		b_ferns[_chunk_idx(x, z)].append({"xf": Transform3D(Basis().rotated(Vector3.UP, rng_tatry_green.randf_range(0.0, TAU)).scaled(Vector3.ONE * sc), Vector3(x, y - 0.06, z)), "col": col, "x": x, "z": z})
		extra_fern_cnt += 1
		if extra_fern_cnt >= 1000:
			break

	var extra_shrub_cnt := 0
	for _a in range(2200):
		var x := rng_tatry_green.randf_range(-260.0, 260.0)
		var z := rng_tatry_green.randf_range(-260.0, 260.0)
		if _is_clear_zone(x, z) or _is_outer_clear(x, z, caves) or _near_corridor(x, z, animal_polys, 2.0):
			continue
		if caves != null and caves.is_near_portal(x, z, 18.0):
			continue
		var y := terrain.get_terrain_height(x, z)
		if y < TerrainMath.WATER_Y + 0.8 or y > 36.0 or terrain.get_terrain_slope_deg(x, z) > 28.0 or terrain.is_water_at(x, z):
			continue
		var sc := rng_tatry_green.randf_range(0.75, 1.44)
		var xf := Transform3D(Basis().rotated(Vector3.UP, rng_tatry_green.randf_range(0.0, TAU)).scaled(Vector3.ONE * sc), Vector3(x, y - 0.08, z))
		var is_low := rng_tatry_green.randf() < 0.52
		var col_spec := {"kind": "brush", "x": x, "z": z, "r": (1.05 if is_low else 1.32) * sc, "top_y": y + 1.1 * sc, "hit": "brush", "climbable": true}
		var col := Color(0.56, 1.08, 0.52).lerp(Color(0.84, 1.16, 0.60), rng_tatry_green.randf())
		(b_shrubs_a if is_low else b_shrubs_b)[_chunk_idx(x, z)].append({"xf": xf, "col": col, "x": x, "z": z, "col_spec": col_spec})
		extra_shrub_cnt += 1
		if extra_shrub_cnt >= 450:
			break

	var tatry_flower_palettes := [
		Color(0.18, 0.44, 1.25),
		Color(1.16, 1.16, 1.12),
		Color(1.22, 1.02, 0.22),
		Color(1.18, 0.36, 0.68)
	]
	var extra_flw_cnt := 0
	for _a in range(8500):
		var x := rng_tatry_green.randf_range(-280.0, 280.0)
		var z := rng_tatry_green.randf_range(-280.0, 280.0)
		if _is_outer_clear(x, z, caves) or _near_corridor(x, z, animal_polys, 1.1):
			continue
		if caves != null and caves.is_near_portal(x, z, 18.0):
			continue
		var y := terrain.get_terrain_height(x, z)
		if y < TerrainMath.WATER_Y + 0.75 or y > 40.0 or terrain.get_terrain_slope_deg(x, z) > 28.0 or terrain.is_water_at(x, z):
			continue
		var sc := rng_tatry_green.randf_range(0.82, 1.48)
		var fcol: Color = tatry_flower_palettes[rng_tatry_green.randi() % tatry_flower_palettes.size()]
		b_wildflowers[_chunk_idx(x, z)].append({"xf": Transform3D(Basis().rotated(Vector3.UP, rng_tatry_green.randf_range(0.0, TAU)).scaled(Vector3.ONE * sc), Vector3(x, y - 0.04, z)), "col": fcol, "x": x, "z": z})
		extra_flw_cnt += 1
		if extra_flw_cnt >= 3400:
			break

	# E) Subalpine Kosodrevina (Dwarf Mountain Pine) Cushions (isolated RNG stream)
	var rng_koso_extra := RandomNumberGenerator.new()
	rng_koso_extra.seed = 202612
	var koso_extra_cnt := 0
	for _a in range(6200):
		var x := rng_koso_extra.randf_range(-280.0, 280.0)
		var z := rng_koso_extra.randf_range(-280.0, 280.0)
		if _is_clear_zone(x, z) or _is_outer_clear(x, z, caves) or _near_corridor(x, z, animal_polys, 2.0):
			continue
		if caves != null and caves.is_near_portal(x, z, 18.0):
			continue
		var y := terrain.get_terrain_height(x, z)
		if y < 20.0 or y > 44.0 or terrain.get_terrain_slope_deg(x, z) > 33.0 or terrain.is_water_at(x, z):
			continue
		var sc := rng_koso_extra.randf_range(0.85, 1.40)
		var k_xf := Transform3D(Basis().rotated(Vector3.UP, rng_koso_extra.randf_range(0.0, TAU)).scaled(Vector3(sc * 1.65, sc * 0.68, sc * 1.65)), Vector3(x, y - 0.10, z))
		var k_col := Color(0.28, 0.52, 0.30).lerp(Color(0.40, 0.64, 0.36), rng_koso_extra.randf())
		var k_spec := {"kind": "brush", "x": x, "z": z, "r": 1.65 * sc, "top_y": y + 0.85 * sc, "hit": "brush", "climbable": true}
		b_shrubs_b[_chunk_idx(x, z)].append({"xf": k_xf, "col": k_col, "x": x, "z": z, "col_spec": k_spec})
		koso_extra_cnt += 1
		if koso_extra_cnt >= 650:
			break

	_prune_trees_overlapping_rocks(paired_specs, b_snags_a, b_snags_b, [b_boulders, b_clusters, b_slabs, b_cliff_walls, b_spires])

	# Mossy Photogrammetric Forest Stumps (~160, isolated RNG stream so prior chunks stay identical)
	var b_stumps := _empty_buckets(chunk_count)
	if pr_stump_lod0 != null:
		var rng_stump := RandomNumberGenerator.new()
		rng_stump.seed = 88429
		var st_cnt := 0
		for _s_i in range(2800):
			var x := rng_stump.randf_range(-340.0, 340.0)
			var z := rng_stump.randf_range(-320.0, 340.0)
			if _is_clear_zone(x, z) or _near_corridor(x, z, animal_polys, 2.8) or _is_outer_clear(x, z, caves):
				continue
			var y := terrain.get_terrain_height(x, z)
			if y < TerrainMath.WATER_Y + 1.4 or y > 34.0 or terrain.get_terrain_slope_deg(x, z) > 25.0:
				continue
			if _near_water(terrain, x, z, 2.2):
				continue
			var st_sc := rng_stump.randf_range(0.85, 1.35)
			var st_xf := Transform3D(Basis().rotated(Vector3.UP, rng_stump.randf_range(0.0, TAU)).scaled(Vector3.ONE * st_sc), Vector3(x, y - 0.05, z))
			var st_col := {"kind": "cyl", "x": x, "z": z, "r": 0.48 * st_sc, "top_y": y + 0.72 * st_sc, "hit": "tree", "climbable": true}
			b_stumps[_chunk_idx(x, z)].append({"xf": st_xf, "col": Color(0.96, 0.96, 0.94), "x": x, "z": z, "col_spec": st_col})
			st_cnt += 1
			if st_cnt >= 160:
				break

	# Near-field photogrammetric ground micro-scatter (0-42m, isolated RNG stream so all prior placements stay unchanged)
	var b_micro_roots := _empty_buckets(chunk_count)
	var b_micro_branches := _empty_buckets(chunk_count)
	var b_micro_moss := _empty_buckets(chunk_count)
	var b_micro_pebbles := _empty_buckets(chunk_count)
	var b_micro_cones := _empty_buckets(chunk_count)
	var rng_micro := RandomNumberGenerator.new()
	rng_micro.seed = 77319
	micro_scatter_count = 0

	if pr_root_cluster != null:
		var r_cnt := 0
		for _i in range(2800):
			var x := rng_micro.randf_range(-195.0, 195.0)
			var z := rng_micro.randf_range(-195.0, 195.0)
			if _is_clear_zone(x, z) or _near_corridor(x, z, animal_polys, 1.4) or _near_water(terrain, x, z, 1.6):
				continue
			var y := terrain.get_terrain_height(x, z)
			var sl := terrain.get_terrain_slope_deg(x, z)
			if y < 12.8 or y > 32.0 or sl > 28.0:
				continue
			var sc := rng_micro.randf_range(0.75, 1.40)
			var bs := _surface_aligned_basis(terrain.get_terrain_normal(x, z), rng_micro.randf_range(0.0, TAU), Vector3.ONE * sc)
			var xf := Transform3D(bs, Vector3(x, y - 0.03, z))
			b_micro_roots[_chunk_idx(x, z)].append({"xf": xf, "col": Color(0.94, 0.92, 0.90), "x": x, "z": z})
			r_cnt += 1
			if r_cnt >= 320:
				break
		micro_scatter_count += r_cnt

	if pr_dry_branches != null:
		var br_cnt := 0
		for _i in range(4200):
			var x := rng_micro.randf_range(-190.0, 190.0)
			var z := rng_micro.randf_range(-190.0, 190.0)
			if _is_clear_zone(x, z) or _near_water(terrain, x, z, 1.2):
				continue
			var y := terrain.get_terrain_height(x, z)
			var sl := terrain.get_terrain_slope_deg(x, z)
			if y < TerrainMath.WATER_Y + 0.7 or y > 34.0 or sl > 28.0:
				continue
			var sc := rng_micro.randf_range(0.70, 1.35)
			var bs := _surface_aligned_basis(terrain.get_terrain_normal(x, z), rng_micro.randf_range(0.0, TAU), Vector3.ONE * sc)
			var xf := Transform3D(bs, Vector3(x, y - 0.02, z))
			b_micro_branches[_chunk_idx(x, z)].append({"xf": xf, "col": Color(0.96, 0.93, 0.88), "x": x, "z": z})
			br_cnt += 1
			if br_cnt >= 650:
				break
		micro_scatter_count += br_cnt

	if pr_moss_clump != null:
		var m_cnt := 0
		for _i in range(4800):
			var x := rng_micro.randf_range(-185.0, 185.0)
			var z := rng_micro.randf_range(-185.0, 185.0)
			if _is_clear_zone(x, z) or _near_water(terrain, x, z, 0.8):
				continue
			var y := terrain.get_terrain_height(x, z)
			var sl := terrain.get_terrain_slope_deg(x, z)
			if y < TerrainMath.WATER_Y + 0.85 or y > 30.0 or sl > 28.0:
				continue
			var sc := rng_micro.randf_range(0.65, 1.45)
			var bs := _surface_aligned_basis(terrain.get_terrain_normal(x, z), rng_micro.randf_range(0.0, TAU), Vector3(sc, sc * 0.85, sc))
			var xf := Transform3D(bs, Vector3(x, y - 0.02, z))
			var col := Color(0.78, 0.94, 0.72).lerp(Color(1.04, 1.00, 0.78), rng_micro.randf())
			b_micro_moss[_chunk_idx(x, z)].append({"xf": xf, "col": col, "x": x, "z": z})
			m_cnt += 1
			if m_cnt >= 750:
				break
		micro_scatter_count += m_cnt

	if pr_pebble_small != null:
		var pb_cnt := 0
		for _i in range(4800):
			var x := rng_micro.randf_range(-195.0, 195.0)
			var z := rng_micro.randf_range(-195.0, 195.0)
			if _near_water(terrain, x, z, 0.4):
				continue
			var y := terrain.get_terrain_height(x, z)
			var sl := terrain.get_terrain_slope_deg(x, z)
			if y < TerrainMath.WATER_Y + 0.25 or y > 48.0 or sl > 36.0 or terrain.is_water_at(x, z):
				continue
			var sc := rng_micro.randf_range(0.55, 1.35)
			var bs := _surface_aligned_basis(terrain.get_terrain_normal(x, z), rng_micro.randf_range(0.0, TAU), Vector3(sc, sc * 0.82, sc))
			var xf := Transform3D(bs, Vector3(x, y - 0.03, z))
			b_micro_pebbles[_chunk_idx(x, z)].append({"xf": xf, "col": Color(0.84, 0.86, 0.88), "x": x, "z": z})
			pb_cnt += 1
			if pb_cnt >= 700:
				break
		micro_scatter_count += pb_cnt

	var cn_cnt := 0
	for _i in range(4200):
		var x := rng_micro.randf_range(-175.0, 175.0)
		var z := rng_micro.randf_range(-175.0, 175.0)
		if _is_clear_zone(x, z) or _near_water(terrain, x, z, 1.4):
			continue
		var y := terrain.get_terrain_height(x, z)
		var sl := terrain.get_terrain_slope_deg(x, z)
		if y < TerrainMath.WATER_Y + 1.0 or y > 31.0 or sl > 26.0:
			continue
		var sc := rng_micro.randf_range(0.75, 1.35)
		var bs := _surface_aligned_basis(terrain.get_terrain_normal(x, z), rng_micro.randf_range(0.0, TAU), Vector3.ONE * sc)
		bs = bs.rotated(bs.x.normalized(), rng_micro.randf_range(1.15, 1.55))
		var xf := Transform3D(bs, Vector3(x, y + 0.025 * sc, z))
		b_micro_cones[_chunk_idx(x, z)].append({"xf": xf, "col": Color(0.88, 0.80, 0.72).lerp(Color(1.06, 0.96, 0.86), rng_micro.randf()), "x": x, "z": z})
		cn_cnt += 1
		if cn_cnt >= 600:
			break
	micro_scatter_count += cn_cnt

	# Extra dense near-field pass across central explored trails & valley shoreline [-75..75, -25..105]
	var vc_cnt := 0
	for _i in range(4200):
		var x := rng_micro.randf_range(-75.0, 75.0)
		var z := rng_micro.randf_range(-25.0, 105.0)
		if _near_water(terrain, x, z, 0.35):
			continue
		var y := terrain.get_terrain_height(x, z)
		var sl := terrain.get_terrain_slope_deg(x, z)
		if y < TerrainMath.WATER_Y + 0.35 or y > 32.0 or sl > 30.0 or terrain.is_water_at(x, z):
			continue
		var n_v := terrain.get_terrain_normal(x, z)
		var kind := _i % 5
		if kind == 0 and pr_moss_clump != null and y >= TerrainMath.WATER_Y + 0.85 and not _is_clear_zone(x, z):
			var sc := rng_micro.randf_range(0.65, 1.35)
			b_micro_moss[_chunk_idx(x, z)].append({"xf": Transform3D(_surface_aligned_basis(n_v, rng_micro.randf_range(0.0, TAU), Vector3(sc, sc * 0.85, sc)), Vector3(x, y - 0.02, z)), "col": Color(0.82, 0.96, 0.74), "x": x, "z": z})
			vc_cnt += 1
		elif kind == 1 and pr_dry_branches != null and not _is_clear_zone(x, z):
			var sc := rng_micro.randf_range(0.65, 1.25)
			b_micro_branches[_chunk_idx(x, z)].append({"xf": Transform3D(_surface_aligned_basis(n_v, rng_micro.randf_range(0.0, TAU), Vector3.ONE * sc), Vector3(x, y - 0.02, z)), "col": Color(0.96, 0.92, 0.86), "x": x, "z": z})
			vc_cnt += 1
		elif kind == 2 and pr_pebble_small != null:
			var sc := rng_micro.randf_range(0.50, 1.25)
			b_micro_pebbles[_chunk_idx(x, z)].append({"xf": Transform3D(_surface_aligned_basis(n_v, rng_micro.randf_range(0.0, TAU), Vector3(sc, sc * 0.80, sc)), Vector3(x, y - 0.02, z)), "col": Color(0.84, 0.86, 0.88), "x": x, "z": z})
			vc_cnt += 1
		elif kind == 3 and pr_root_cluster != null and y >= 12.8 and not _is_clear_zone(x, z) and not _near_corridor(x, z, animal_polys, 1.4):
			var sc := rng_micro.randf_range(0.75, 1.25)
			b_micro_roots[_chunk_idx(x, z)].append({"xf": Transform3D(_surface_aligned_basis(n_v, rng_micro.randf_range(0.0, TAU), Vector3.ONE * sc), Vector3(x, y - 0.03, z)), "col": Color(0.94, 0.92, 0.90), "x": x, "z": z})
			vc_cnt += 1
		elif not _is_clear_zone(x, z):
			var sc := rng_micro.randf_range(0.80, 1.30)
			var bs := _surface_aligned_basis(n_v, rng_micro.randf_range(0.0, TAU), Vector3.ONE * sc)
			bs = bs.rotated(bs.x.normalized(), rng_micro.randf_range(1.15, 1.55))
			b_micro_cones[_chunk_idx(x, z)].append({"xf": Transform3D(bs, Vector3(x, y + 0.025 * sc, z)), "col": Color(0.96, 0.86, 0.76), "x": x, "z": z})
			vc_cnt += 1
		if vc_cnt >= 1350:
			break
	micro_scatter_count += vc_cnt

	if pr_moss_clump != null:
		var rng_moss_extra := RandomNumberGenerator.new()
		rng_moss_extra.seed = 202609
		var xm_cnt := 0
		for _i in range(2800):
			var x := rng_moss_extra.randf_range(-140.0, 140.0)
			var z := rng_moss_extra.randf_range(-140.0, 140.0)
			if _is_clear_zone(x, z) or _near_water(terrain, x, z, 0.8) or (caves != null and caves.is_near_portal(x, z, 18.0)):
				continue
			var y := terrain.get_terrain_height(x, z)
			var sl := terrain.get_terrain_slope_deg(x, z)
			if y < TerrainMath.WATER_Y + 0.85 or y > 34.0 or sl > 28.0:
				continue
			var sc := rng_moss_extra.randf_range(0.55, 1.05)
			var bs := _surface_aligned_basis(terrain.get_terrain_normal(x, z), rng_moss_extra.randf_range(0.0, TAU), Vector3(sc, sc * 0.85, sc))
			var col := Color(0.60, 1.12, 0.56).lerp(Color(0.84, 1.18, 0.64), rng_moss_extra.randf())
			b_micro_moss[_chunk_idx(x, z)].append({"xf": Transform3D(bs, Vector3(x, y - 0.02, z)), "col": col, "x": x, "z": z})
			xm_cnt += 1
			if xm_cnt >= 500:
				break
		micro_scatter_count += xm_cnt

	for c in range(chunk_count):
		for sp_var in paired_specs:
			var sp: Dictionary = sp_var
			var bkts: Array = sp["buckets"]
			_spawn_paired_chunk(c, bkts[c], sp["trunk"], sp["t_mat"], sp["fol"], sp["f_mat"], sp.get("lod0"), 92.0)
		_spawn_single_chunk(c, b_snags_a[c], snag_spire_mesh, snag_bark_mat, false, true, true, 420.0, "", null, 160.0, "rock_lod1")
		_spawn_single_chunk(c, b_snags_b[c], snag_forked_mesh, snag_bark_mat, false, true, true, 420.0, "", null, 160.0, "rock_lod1")
		_spawn_single_chunk(c, b_shrubs_a[c], shrub_low_mesh, ash_foliage_mat, true, false, true, 145.0, "", pr_shrub_lod0, 52.0)
		_spawn_single_chunk(c, b_shrubs_b[c], shrub_wide_mesh, ash_foliage_mat, true, false, true, 145.0, "", pr_shrub_lod0, 52.0)
		_spawn_single_chunk(c, b_ferns[c], fern_mesh, fern_mat, true, false, true, 120.0, "", pr_fern_lod0, 45.0)
		_spawn_single_chunk(c, b_reeds[c], reed_mesh, reed_mat, true, false, true, 122.0)
		_spawn_single_chunk(c, b_grass[c], grass_mesh, grass_mat, true, false, true, 114.0)
		_spawn_single_chunk(c, b_wildflowers[c], wildflower_mesh, wildflower_mat, true, false, true, 108.0)
		_spawn_single_chunk(c, b_scree[c], scree_mesh, mossy_rock_mat, true, false, true, 115.0)
		_spawn_single_chunk(c, b_boulders[c], boulder_mesh, mossy_rock_mat, true, true, true, 420.0, "boulder", pr_boulder_lod0, 115.0, "rock_lod1")
		_spawn_single_chunk(c, b_clusters[c], cluster_mesh, mossy_rock_mat, true, true, true, 680.0, "cluster", pr_cluster_lod0, 115.0, "landmark_lod1")
		_spawn_single_chunk(c, b_cliff_walls[c], cliff_wall_mesh, mossy_rock_mat, true, true, true, 680.0, "cliff_wall", pr_cliff_lod0, 135.0, "landmark_lod1")
		_spawn_single_chunk(c, b_slabs[c], slab_mesh, mossy_rock_mat, true, true, true, 680.0, "slab", pr_slab_lod0, 115.0, "landmark_lod1")
		_spawn_single_chunk(c, b_spires[c], spire_mesh, mossy_rock_mat, true, true, true, 680.0, "spire", null, 160.0, "landmark_lod1")
		_spawn_single_chunk(c, b_logs[c], log_mesh, mossy_rock_mat, true, true, true, 420.0, "", pr_log_lod0, 120.0, "rock_lod1")
		if pr_stump_lod0 != null:
			_spawn_single_chunk(c, b_stumps[c], pr_stump_lod0, null, true, false, true, 110.0)
		if pr_root_cluster != null:
			_spawn_single_chunk(c, b_micro_roots[c], pr_root_cluster, null, true, false, true, 72.0)
		if pr_dry_branches != null:
			_spawn_single_chunk(c, b_micro_branches[c], pr_dry_branches, null, true, false, true, 72.0)
		if pr_moss_clump != null:
			_spawn_single_chunk(c, b_micro_moss[c], pr_moss_clump, null, true, false, true, 72.0)
		if pr_pebble_small != null:
			_spawn_single_chunk(c, b_micro_pebbles[c], pr_pebble_small, mossy_rock_mat, true, false, true, 72.0)
		_spawn_single_chunk(c, b_micro_cones[c], pine_cone_mesh, pine_cone_mat, true, false, true, 72.0)
		_spawn_single_chunk(c, b_kelp[c], kelp_mesh, aquatic_flora_mat, true, false, false, 105.0)
		_spawn_single_chunk(c, b_riverweed[c], riverweed_mesh, aquatic_flora_mat, true, false, false, 95.0)
		_spawn_single_chunk(c, b_lily_pads[c], lily_pad_mesh, lily_mat, true, false, false, 115.0)
		_spawn_single_chunk(c, b_lily_flowers[c], lily_flower_mesh, lily_mat, true, false, false, 95.0)
		_spawn_single_chunk(c, b_sub_stones[c], sub_stone_mesh, mossy_rock_mat, true, false, false, 115.0)

	_rock_bodies.resize(chunk_count)
	_rock_shapes.resize(chunk_count)
	for c in range(chunk_count):
		var body := StaticBody3D.new()
		body.collision_layer = 2
		body.collision_mask = 0
		var col_shape := CollisionShape3D.new()
		body.add_child(col_shape)
		add_child(body)
		_rock_bodies[c] = body
		_rock_shapes[c] = col_shape
		_rebuild_rock_chunk_collider(c)
	_spawn_distant_impostor_forest(terrain)

func _setup_velicka_nature(terrain: TerrainSystem, paired_specs: Array, chunk_count: int, rng: RandomNumberGenerator, shrub_low_mesh: Mesh, pr_shrub_lod0: Mesh, grass_mesh: Mesh, wildflower_mesh: Mesh, scree_mesh: Mesh, boulder_mesh: Mesh, pr_boulder_lod0: Mesh, cluster_mesh: Mesh, pr_cluster_lod0: Mesh, slab_mesh: Mesh, pr_slab_lod0: Mesh, fern_mesh: Mesh, pr_fern_lod0: Mesh) -> void:
	var b_shrubs := _empty_buckets(chunk_count)
	var b_ferns := _empty_buckets(chunk_count)
	var b_grass := _empty_buckets(chunk_count)
	var b_wildflowers := _empty_buckets(chunk_count)
	var b_scree := _empty_buckets(chunk_count)
	var b_boulders := _empty_buckets(chunk_count)
	var b_clusters := _empty_buckets(chunk_count)
	var b_slabs := _empty_buckets(chunk_count)

	# Collect trail corridor points from real OSM routes so flora is lush along hikes
	var trail_pts: Array[Vector2] = []
	for tr_var in terrain.real_map_data.get("trails", []):
		var tr: Dictionary = tr_var
		var pts: Array = tr.get("points", [])
		for i in range(0, pts.size(), 2):
			var p: Array = pts[i]
			trail_pts.append(Vector2(float(p[0]), float(p[1])))
	if trail_pts.is_empty():
		trail_pts.append(Vector2(48.0, -649.0))
	# Keep clear of all huts/buildings in the current real Tatras map
	var bld_clears: Array[Dictionary] = []
	for bld_var in terrain.real_map_data.get("buildings", []):
		var bd: Dictionary = bld_var
		var b_rad := 44.0 if String(bd.get("type", "")) == "sliezsky_dom" else 28.0
		bld_clears.append({"pos": Vector2(float(bd.get("x", 0.0)), float(bd.get("z", 0.0))), "rad": b_rad})
	var near_bld := func(x: float, z: float, min_d: float) -> bool:
		for bp in bld_clears:
			var r := maxf(min_d, float(bp["rad"]))
			var p: Vector2 = bp["pos"]
			var dx := x - p.x
			var dz := z - p.y
			if dx * dx + dz * dz < r * r:
				return true
		return false

	# O(1) spatial hash grid for trail clearance across large Tatras maps
	var trail_grid := {}
	for tp in trail_pts:
		var tk := Vector2i(int(floor(tp.x / 12.0)), int(floor(tp.y / 12.0)))
		if not trail_grid.has(tk):
			trail_grid[tk] = []
		(trail_grid[tk] as Array).append(tp)
	var near_trail := func(x: float, z: float, min_d: float) -> bool:
		var md2 := min_d * min_d
		var gx := int(floor(x / 12.0))
		var gz := int(floor(z / 12.0))
		for ddx in range(-1, 2):
			for ddz in range(-1, 2):
				var tk := Vector2i(gx + ddx, gz + ddz)
				if not trail_grid.has(tk):
					continue
				for tp_var in trail_grid[tk]:
					var tp: Vector2 = tp_var
					var dx := x - tp.x
					var dz := z - tp.y
					if dx * dx + dz * dz < md2:
						return true
		return false

	var is_mega := terrain.world_size > 8000.0
	var spruce_target := 7000 if is_mega else 4500
	var spruce_tries := 42000 if is_mega else 26000
	var koso_target := 2400 if is_mega else 1800
	var koso_tries := 22000 if is_mega else 16000
	var boulder_target := 1200 if is_mega else 900
	var boulder_tries := 12000 if is_mega else 9000

	# Partition trail anchors by real Tatras elevation belts for lush, targeted flora
	var elev_off := terrain.elevation_offset_m
	var low_pts: Array[Vector2] = []
	var mid_pts: Array[Vector2] = []
	var high_pts: Array[Vector2] = []
	for tp in trail_pts:
		var t_asl := terrain.get_terrain_height(tp.x, tp.y) + elev_off
		if t_asl <= 1575.0:
			low_pts.append(tp)
		if t_asl >= 1460.0 and t_asl <= 1920.0:
			mid_pts.append(tp)
		if t_asl >= 1520.0:
			high_pts.append(tp)
	if low_pts.is_empty():
		low_pts = trail_pts
	if mid_pts.is_empty():
		mid_pts = trail_pts
	if high_pts.is_empty():
		high_pts = trail_pts

	# 1A. Dense Montane Norway Spruce, Alpine Larch & Pines (950 - 1565m ASL, lush corridor around trails)
	var spruce_cnt := 0
	for _a in range(spruce_tries):
		if spruce_cnt >= spruce_target:
			break
		var anchor := low_pts[rng.randi() % low_pts.size()]
		var ang := rng.randf_range(0.0, TAU)
		var rad := sqrt(rng.randf()) * 56.0
		var x := clampf(anchor.x + cos(ang) * rad, -terrain.play_limit, terrain.play_limit)
		var z := clampf(anchor.y + sin(ang) * rad, -terrain.play_limit, terrain.play_limit)
		if near_bld.call(x, z, 28.0):
			continue
		if near_trail.call(x, z, 5.2) or terrain.is_water_at(x, z):
			continue
		var y := terrain.get_terrain_height(x, z)
		var asl := y + elev_off
		var slope := terrain.get_terrain_slope_deg(x, z)
		if slope > 35.0 or asl > 1565.0:
			continue
		if asl > 1480.0 and rng.randf() > clampf((1565.0 - asl) / 85.0, 0.05, 1.0):
			continue
		var variant_idx := 0
		var roll := rng.randf()
		var col := Color(0.56, 0.98, 0.60).lerp(Color(0.76, 1.08, 0.66), rng.randf())
		if asl > 1380.0 and roll < 0.20:
			variant_idx = 4 # alpine larch
			col = Color(0.72, 1.12, 0.56).lerp(Color(0.92, 1.18, 0.58), rng.randf())
		elif asl > 1420.0 and roll < 0.55:
			variant_idx = 2 # windswept spruce
		elif roll < 0.36:
			variant_idx = 0
		elif roll < 0.68:
			variant_idx = 1
		elif roll < 0.85:
			variant_idx = 3
		else:
			variant_idx = 5 # pine
		var sc := rng.randf_range(0.95, 1.85) * lerpf(1.0, 0.70, clampf((asl - 1350.0) / 220.0, 0.0, 1.0))
		var sink := 0.24 + (slope / 45.0) * 0.45
		var xf := _make_tree_xform(x, y, z, rng.randf_range(0.0, TAU), sc, sc * rng.randf_range(0.88, 1.22), sc, rng.randf_range(-0.05, 0.05), rng.randf_range(-0.05, 0.05), sink)
		var r_col := (0.48 if variant_idx == 3 else 0.72) * sc
		var col_spec := {"kind": "cyl", "x": x, "z": z, "r": r_col, "top_y": y + 8.0 * sc, "hit": "tree", "climbable": false}
		(paired_specs[variant_idx]["buckets"] as Array)[_chunk_idx(x, z)].append({"xf": xf, "col": col, "x": x, "z": z, "col_spec": col_spec})
		_record_tree(x, z, r_col)
		spruce_cnt += 1

	# 1B. Subalpine Kosodrevina (Dwarf Mountain Pine, 1480 - 1900m ASL around Sliezsky dom & Kvetnica)
	var koso_cnt := 0
	for _a in range(koso_tries):
		if koso_cnt >= koso_target:
			break
		var anchor := mid_pts[rng.randi() % mid_pts.size()]
		var ang := rng.randf_range(0.0, TAU)
		var rad := sqrt(rng.randf()) * 58.0
		var x := clampf(anchor.x + cos(ang) * rad, -terrain.play_limit, terrain.play_limit)
		var z := clampf(anchor.y + sin(ang) * rad, -terrain.play_limit, terrain.play_limit)
		if near_bld.call(x, z, 24.0):
			continue
		if near_trail.call(x, z, 4.6) or terrain.is_water_at(x, z):
			continue
		var y := terrain.get_terrain_height(x, z)
		var asl := y + elev_off
		if terrain.get_terrain_slope_deg(x, z) > 36.0 or asl < 1480.0 or asl > 1910.0:
			continue
		var k_idx := 14 if rng.randf() < 0.6 else 15
		var sc := rng.randf_range(1.1, 2.15)
		var xf := _make_tree_xform(x, y, z, rng.randf_range(0.0, TAU), sc, sc * rng.randf_range(0.75, 1.15), sc, rng.randf_range(-0.08, 0.08), rng.randf_range(-0.08, 0.08), 0.30)
		var col := Color(0.32, 0.62, 0.34).lerp(Color(0.46, 0.74, 0.40), rng.randf())
		(paired_specs[k_idx]["buckets"] as Array)[_chunk_idx(x, z)].append({"xf": xf, "col": col, "x": x, "z": z})
		koso_cnt += 1

	total_tree_count = spruce_cnt + koso_cnt

	# 2. Granite boulders, slabs, scree, shrubs, alpine grass & wildflowers along valley corridors
	var bld_cnt := 0
	for _i in range(boulder_tries):
		var anchor := trail_pts[rng.randi() % trail_pts.size()]
		var ang := rng.randf_range(0.0, TAU)
		var rad := sqrt(rng.randf()) * 46.0
		var x := clampf(anchor.x + cos(ang) * rad, -terrain.play_limit, terrain.play_limit)
		var z := clampf(anchor.y + sin(ang) * rad, -terrain.play_limit, terrain.play_limit)
		if near_bld.call(x, z, 20.0) or terrain.is_water_at(x, z):
			continue
		if near_trail.call(x, z, 5.5):
			continue
		var y := terrain.get_terrain_height(x, z)
		var asl := y + elev_off
		var slope := terrain.get_terrain_slope_deg(x, z)
		if asl > 1520.0 and bld_cnt < boulder_target and rng.randf() < 0.38:
			var sc := rng.randf_range(0.65, 2.2)
			var bs := _surface_aligned_basis(terrain.get_terrain_normal(x, z), rng.randf_range(0.0, TAU), Vector3(sc, sc * rng.randf_range(0.7, 1.15), sc * rng.randf_range(0.8, 1.25)))
			var col := Color(0.56, 0.57, 0.59).lerp(Color(0.74, 0.74, 0.73), rng.randf())
			var roll_b := rng.randf()
			if roll_b < 0.62:
				b_boulders[_chunk_idx(x, z)].append({"xf": Transform3D(bs, Vector3(x, y - 0.18 * sc, z)), "col": col, "x": x, "z": z})
			elif roll_b < 0.85:
				b_slabs[_chunk_idx(x, z)].append({"xf": Transform3D(bs, Vector3(x, y - 0.22 * sc, z)), "col": col, "x": x, "z": z})
			else:
				b_clusters[_chunk_idx(x, z)].append({"xf": Transform3D(bs, Vector3(x, y - 0.25 * sc, z)), "col": col, "x": x, "z": z})
			bld_cnt += 1
		elif asl < 1920.0 and slope < 30.0:
			var gr := rng.randf()
			if gr < 0.18:
				var sc := rng.randf_range(0.65, 1.35)
				var bs := _surface_aligned_basis(terrain.get_terrain_normal(x, z), rng.randf_range(0.0, TAU), Vector3(sc, sc, sc))
				b_shrubs[_chunk_idx(x, z)].append({"xf": Transform3D(bs, Vector3(x, y - 0.08, z)), "col": Color(0.45, 0.72, 0.42).lerp(Color(0.62, 0.86, 0.50), rng.randf()), "x": x, "z": z})
			elif asl < 1550.0 and gr < 0.30:
				var sc := rng.randf_range(0.7, 1.3)
				var bs := _surface_aligned_basis(terrain.get_terrain_normal(x, z), rng.randf_range(0.0, TAU), Vector3(sc, sc, sc))
				b_ferns[_chunk_idx(x, z)].append({"xf": Transform3D(bs, Vector3(x, y - 0.04, z)), "col": Color(0.54, 0.90, 0.48), "x": x, "z": z})
			elif gr < 0.78:
				var sc := rng.randf_range(0.8, 1.45)
				var bs := _surface_aligned_basis(terrain.get_terrain_normal(x, z), rng.randf_range(0.0, TAU), Vector3(sc, sc, sc))
				b_grass[_chunk_idx(x, z)].append({"xf": Transform3D(bs, Vector3(x, y - 0.02, z)), "col": Color(0.62, 0.88, 0.44).lerp(Color(0.84, 0.90, 0.52), rng.randf()), "x": x, "z": z})
			else:
				var sc := rng.randf_range(0.75, 1.35)
				var bs := _surface_aligned_basis(terrain.get_terrain_normal(x, z), rng.randf_range(0.0, TAU), Vector3(sc, sc, sc))
				b_wildflowers[_chunk_idx(x, z)].append({"xf": Transform3D(bs, Vector3(x, y - 0.02, z)), "col": Color(0.95, 0.92, 0.65).lerp(Color(0.90, 0.65, 0.95), rng.randf()), "x": x, "z": z})
		elif asl >= 1750.0 and slope < 38.0:
			var sc := rng.randf_range(0.8, 1.9)
			var bs := _surface_aligned_basis(terrain.get_terrain_normal(x, z), rng.randf_range(0.0, TAU), Vector3(sc, sc * 0.75, sc))
			b_scree[_chunk_idx(x, z)].append({"xf": Transform3D(bs, Vector3(x, y - 0.05, z)), "col": Color(0.58, 0.59, 0.61), "x": x, "z": z})

	for c in range(chunk_count):
		for sp_var in paired_specs:
			var sp: Dictionary = sp_var
			var bkts: Array = sp["buckets"]
			_spawn_paired_chunk(c, bkts[c], sp["trunk"], sp["t_mat"], sp["fol"], sp["f_mat"], sp.get("lod0"), 260.0)
		_spawn_single_chunk(c, b_shrubs[c], shrub_low_mesh, ash_foliage_mat, true, false, true, 320.0, "", pr_shrub_lod0, 140.0)
		_spawn_single_chunk(c, b_ferns[c], fern_mesh, fern_mat, true, false, true, 240.0, "", pr_fern_lod0, 110.0)
		_spawn_single_chunk(c, b_grass[c], grass_mesh, grass_mat, true, false, true, 240.0)
		_spawn_single_chunk(c, b_wildflowers[c], wildflower_mesh, wildflower_mat, true, false, true, 240.0)
		_spawn_single_chunk(c, b_scree[c], scree_mesh, mossy_rock_mat, true, false, true, 300.0)
		_spawn_single_chunk(c, b_boulders[c], boulder_mesh, mossy_rock_mat, true, true, true, 720.0, "boulder", pr_boulder_lod0, 240.0, "rock_lod1")
		_spawn_single_chunk(c, b_clusters[c], cluster_mesh, mossy_rock_mat, true, true, true, 900.0, "cluster", pr_cluster_lod0, 240.0, "landmark_lod1")
		_spawn_single_chunk(c, b_slabs[c], slab_mesh, mossy_rock_mat, true, true, true, 900.0, "slab", pr_slab_lod0, 240.0, "landmark_lod1")

	_rock_bodies.resize(chunk_count)
	_rock_shapes.resize(chunk_count)
	for c in range(chunk_count):
		var body := StaticBody3D.new()
		body.collision_layer = 2
		body.collision_mask = 0
		var col_shape := CollisionShape3D.new()
		body.add_child(col_shape)
		add_child(body)
		_rock_bodies[c] = body
		_rock_shapes[c] = col_shape
		_rebuild_rock_chunk_collider(c)
	print("VELICKA_NATURE trees=%d boulders=%d" % [total_tree_count, bld_cnt])

func _empty_buckets(n: int) -> Array:
	var out := []
	for _i in range(n):
		out.append([])
	return out

func _chunk_center(c: int) -> Vector3:
	var cx := c % SPATIAL_CHUNKS
	var cz := c / SPATIAL_CHUNKS
	var wx := -_half_world + (float(cx) + 0.5) * _chunk_span
	var wz := -_half_world + (float(cz) + 0.5) * _chunk_span
	var wy := _terrain_ref.get_terrain_height(wx, wz) if (_terrain_ref != null and _terrain_ref.is_real_tatry_map()) else 0.0
	return Vector3(wx, wy, wz)

func _spawn_paired_chunk(c: int, items: Array, mesh_a: Mesh, mat_a: Material, mesh_b: Mesh, mat_b: Material, lod0_mesh: Mesh = null, lod_dist: float = 165.0) -> void:
	if items.is_empty():
		return
	var c_center := _chunk_center(c)
	var mm_a := MultiMesh.new()
	mm_a.transform_format = MultiMesh.TRANSFORM_3D
	mm_a.instance_count = items.size()
	mm_a.mesh = mesh_a

	var mm_b := MultiMesh.new()
	mm_b.transform_format = MultiMesh.TRANSFORM_3D
	mm_b.use_colors = true
	mm_b.instance_count = items.size()
	mm_b.mesh = mesh_b

	var mm_lod0: MultiMesh = null
	if lod0_mesh != null:
		mm_lod0 = MultiMesh.new()
		mm_lod0.transform_format = MultiMesh.TRANSFORM_3D
		mm_lod0.use_colors = true
		mm_lod0.instance_count = items.size()
		mm_lod0.mesh = lod0_mesh
		photoreal_lod_active = true

	var local_min := Vector3(1e9, 1e9, 1e9)
	var local_max := Vector3(-1e9, -1e9, -1e9)
	for i in range(items.size()):
		var it: Dictionary = items[i]
		var xf: Transform3D = it["xf"]
		var local_xf := Transform3D(xf.basis, xf.origin - c_center)
		local_min = local_min.min(local_xf.origin - Vector3(4.0, 2.0, 4.0))
		local_max = local_max.max(local_xf.origin + Vector3(4.0, 14.0, 4.0))
		mm_a.set_instance_transform(i, local_xf)
		mm_b.set_instance_transform(i, local_xf)
		mm_b.set_instance_color(i, it["col"])
		var mms_list := [mm_a, mm_b]
		if mm_lod0 != null:
			mm_lod0.set_instance_transform(i, local_xf)
			mm_lod0.set_instance_color(i, it["col"])
			mms_list.append(mm_lod0)
		var cleared_ref := {}
		(chunk_buckets[c] as Array).append({
			"x": it["x"],
			"z": it["z"],
			"mms": mms_list,
			"idx": i,
			"base_xf": local_xf,
			"cleared": cleared_ref,
			"col_spec": it.get("col_spec", null)
		})
		if it.has("col_spec"):
			var cs: Dictionary = (it["col_spec"] as Dictionary).duplicate()
			cs["cleared"] = cleared_ref
			(collider_chunks[c] as Array).append(cs)
			_col_cells.clear()

	var velicka_aabb := AABB(local_min, (local_max - local_min).max(Vector3(10.0, 10.0, 10.0)))
	var is_vel := _terrain_ref != null and _terrain_ref.is_real_tatry_map()

	if mm_lod0 != null:
		var mmi_lod0 := MultiMeshInstance3D.new()
		mmi_lod0.position = c_center
		mmi_lod0.multimesh = mm_lod0
		if is_vel:
			mmi_lod0.custom_aabb = velicka_aabb
		mmi_lod0.material_override = null
		mmi_lod0.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON
		mmi_lod0.visibility_range_end = lod_dist
		mmi_lod0.visibility_range_end_margin = 4.0
		mmi_lod0.visibility_range_fade_mode = GeometryInstance3D.VISIBILITY_RANGE_FADE_SELF
		add_child(mmi_lod0)
		_lod_managed_nodes.append({"node": mmi_lod0, "base_begin": 0.0, "base_end": lod_dist, "base_margin": 4.0, "role": "lod0", "base_shadow": true})

	var paired_roles := [
		{"mm": mm_a, "mat": mat_a, "role": "tree_trunk_lod1", "end": 520.0 if is_vel else 260.0, "end_margin": 16.0},
		{"mm": mm_b, "mat": mat_b, "role": "tree_canopy_lod1", "end": 1200.0 if is_vel else 700.0, "end_margin": 24.0}
	]
	for pair_var in paired_roles:
		var pair: Dictionary = pair_var
		var mmi := MultiMeshInstance3D.new()
		mmi.position = c_center
		mmi.multimesh = pair["mm"]
		if is_vel:
			mmi.custom_aabb = velicka_aabb
		mmi.material_override = pair["mat"]
		mmi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON
		var b_start := lod_dist if mm_lod0 != null else 0.0
		var b_mar := 4.0 if mm_lod0 != null else 0.0
		if mm_lod0 != null:
			mmi.visibility_range_begin = b_start
			mmi.visibility_range_begin_margin = b_mar
		mmi.visibility_range_end = float(pair["end"])
		mmi.visibility_range_end_margin = float(pair["end_margin"])
		mmi.visibility_range_fade_mode = GeometryInstance3D.VISIBILITY_RANGE_FADE_SELF
		_lod_managed_nodes.append({"node": mmi, "base_begin": b_start, "base_end": float(pair["end"]), "base_margin": b_mar, "role": String(pair["role"]), "base_shadow": true})
		add_child(mmi)

func _spawn_single_chunk(
	c: int,
	items: Array,
	mesh: Mesh,
	mat: Material,
	use_colors: bool,
	cast_shadow: bool,
	track_clearing: bool,
	vis_end: float = 0.0,
	rock_mesh_key: String = "",
	lod0_mesh: Mesh = null,
	lod_dist: float = 160.0,
	role_override: String = ""
) -> void:
	if items.is_empty():
		return
	var c_center := _chunk_center(c)
	var use_lod_pair := lod0_mesh != null
	var skip_lod1 := use_lod_pair and vis_end > 0.0 and vis_end <= lod_dist + 0.5

	var mm: MultiMesh = null
	if not skip_lod1:
		mm = MultiMesh.new()
		mm.transform_format = MultiMesh.TRANSFORM_3D
		mm.use_colors = use_colors
		mm.instance_count = items.size()
		mm.mesh = mesh

	var mm_lod0: MultiMesh = null
	if use_lod_pair:
		mm_lod0 = MultiMesh.new()
		mm_lod0.transform_format = MultiMesh.TRANSFORM_3D
		mm_lod0.use_colors = true
		mm_lod0.instance_count = items.size()
		mm_lod0.mesh = lod0_mesh
		photoreal_lod_active = true

	var local_min := Vector3(1e9, 1e9, 1e9)
	var local_max := Vector3(-1e9, -1e9, -1e9)
	for i in range(items.size()):
		var it: Dictionary = items[i]
		var xf: Transform3D = it["xf"]
		var local_xf := Transform3D(xf.basis, xf.origin - c_center)
		local_min = local_min.min(local_xf.origin - Vector3(3.0, 2.0, 3.0))
		local_max = local_max.max(local_xf.origin + Vector3(3.0, 6.0, 3.0))
		var mms_list := []
		if mm != null:
			mm.set_instance_transform(i, local_xf)
			if use_colors:
				mm.set_instance_color(i, it["col"])
			mms_list.append(mm)
		if mm_lod0 != null:
			mm_lod0.set_instance_transform(i, local_xf)
			mm_lod0.set_instance_color(i, it["col"])
			mms_list.append(mm_lod0)
		if track_clearing:
			var cleared_ref := {}
			(chunk_buckets[c] as Array).append({
				"x": it["x"],
				"z": it["z"],
				"mms": mms_list,
				"idx": i,
				"base_xf": local_xf,
				"cleared": cleared_ref,
				"is_rock": rock_mesh_key != "" or it.has("col_spec"),
				"col_spec": it.get("col_spec", null)
			})
			if it.has("col_spec"):
				var cs: Dictionary = (it["col_spec"] as Dictionary).duplicate()
				cs["cleared"] = cleared_ref
				(collider_chunks[c] as Array).append(cs)
				_col_cells.clear()
			if rock_mesh_key != "":
				(_rock_mesh_chunks[c] as Array).append({
					"xf": xf,
					"mesh_key": rock_mesh_key,
					"cleared": cleared_ref
				})

	var velicka_aabb := AABB(local_min, (local_max - local_min).max(Vector3(10.0, 10.0, 10.0)))
	var is_vel := _terrain_ref != null and _terrain_ref.is_real_tatry_map()

	if mm_lod0 != null:
		var mmi0 := MultiMeshInstance3D.new()
		mmi0.position = c_center
		mmi0.multimesh = mm_lod0
		if is_vel:
			mmi0.custom_aabb = velicka_aabb
		mmi0.material_override = null
		mmi0.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON if cast_shadow else GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		mmi0.visibility_range_end = lod_dist
		mmi0.visibility_range_end_margin = 4.0
		mmi0.visibility_range_fade_mode = GeometryInstance3D.VISIBILITY_RANGE_FADE_SELF
		add_child(mmi0)
		_lod_managed_nodes.append({"node": mmi0, "base_begin": 0.0, "base_end": lod_dist, "base_margin": 4.0, "role": "lod0", "base_shadow": cast_shadow})

	if mm != null:
		var mmi := MultiMeshInstance3D.new()
		mmi.position = c_center
		mmi.multimesh = mm
		if is_vel:
			mmi.custom_aabb = velicka_aabb
		mmi.material_override = mat
		mmi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON if cast_shadow else GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		var b_start := 0.0
		var b_mar := 0.0
		if use_lod_pair:
			b_start = lod_dist
			b_mar = 4.0
			mmi.visibility_range_begin = b_start
			mmi.visibility_range_begin_margin = b_mar
			mmi.visibility_range_fade_mode = GeometryInstance3D.VISIBILITY_RANGE_FADE_SELF
		if vis_end > 0.0:
			mmi.visibility_range_end = vis_end
			mmi.visibility_range_end_margin = 12.0 if vis_end >= 200.0 else 4.0
			mmi.visibility_range_fade_mode = GeometryInstance3D.VISIBILITY_RANGE_FADE_SELF
		var r_name := role_override if role_override != "" else ("lod1" if use_lod_pair else "detail")
		_lod_managed_nodes.append({"node": mmi, "base_begin": b_start, "base_end": vis_end, "base_margin": b_mar, "role": r_name, "base_shadow": cast_shadow})
		add_child(mmi)

func _decimate_mesh_faces(src_mesh: ArrayMesh, grid_res: int = 10) -> PackedVector3Array:
	var out := PackedVector3Array()
	if src_mesh == null or src_mesh.get_surface_count() == 0:
		return out
	var raw_faces := src_mesh.get_faces()
	if raw_faces.size() < 3:
		return out
	var aabb := src_mesh.get_aabb()
	var sz := Vector3(maxf(aabb.size.x, 0.01), maxf(aabb.size.y, 0.01), maxf(aabb.size.z, 0.01))
	var g := float(grid_res)
	var sums := {}
	var counts := {}

	for vi in range(raw_faces.size()):
		var v := raw_faces[vi]
		var ix := clampi(int(floor((v.x - aabb.position.x) / sz.x * g)), 0, grid_res)
		var iy := clampi(int(floor((v.y - aabb.position.y) / sz.y * g)), 0, grid_res)
		var iz := clampi(int(floor((v.z - aabb.position.z) / sz.z * g)), 0, grid_res)
		var k := (ix * 1024 + iy) * 1024 + iz
		if sums.has(k):
			sums[k] = (sums[k] as Vector3) + v
			counts[k] = int(counts[k]) + 1
		else:
			sums[k] = v
			counts[k] = 1

	var centroids := {}
	for k in sums.keys():
		centroids[k] = (sums[k] as Vector3) / float(counts[k])

	var seen_tris := {}
	var tri_count := raw_faces.size() / 3
	for ti in range(tri_count):
		var v0 := raw_faces[ti * 3]
		var v1 := raw_faces[ti * 3 + 1]
		var v2 := raw_faces[ti * 3 + 2]
		var k0 := (clampi(int(floor((v0.x - aabb.position.x) / sz.x * g)), 0, grid_res) * 1024 + clampi(int(floor((v0.y - aabb.position.y) / sz.y * g)), 0, grid_res)) * 1024 + clampi(int(floor((v0.z - aabb.position.z) / sz.z * g)), 0, grid_res)
		var k1 := (clampi(int(floor((v1.x - aabb.position.x) / sz.x * g)), 0, grid_res) * 1024 + clampi(int(floor((v1.y - aabb.position.y) / sz.y * g)), 0, grid_res)) * 1024 + clampi(int(floor((v1.z - aabb.position.z) / sz.z * g)), 0, grid_res)
		var k2 := (clampi(int(floor((v2.x - aabb.position.x) / sz.x * g)), 0, grid_res) * 1024 + clampi(int(floor((v2.y - aabb.position.y) / sz.y * g)), 0, grid_res)) * 1024 + clampi(int(floor((v2.z - aabb.position.z) / sz.z * g)), 0, grid_res)
		if k0 == k1 or k1 == k2 or k0 == k2:
			continue
		var a := mini(k0, mini(k1, k2))
		var c := maxi(k0, maxi(k1, k2))
		var b := k0 + k1 + k2 - a - c
		var tk := Vector3i(a, b, c)
		if seen_tris.has(tk):
			continue
		seen_tris[tk] = true
		var p0: Vector3 = centroids[k0]
		var p1: Vector3 = centroids[k1]
		var p2: Vector3 = centroids[k2]
		var orig_n := (v1 - v0).cross(v2 - v0)
		var dec_n := (p1 - p0).cross(p2 - p0)
		if orig_n.length_squared() > 1e-8 and dec_n.length_squared() > 1e-8 and orig_n.dot(dec_n) < 0.0:
			var tmp := p1
			p1 = p2
			p2 = tmp
		out.append(p0)
		out.append(p1)
		out.append(p2)

	if out.size() < 36:
		return raw_faces
	return out

func _collect_gltf_meshes(node: Node, parent_xf: Transform3D, out: Array) -> void:
	var cur_xf := parent_xf
	if node is Node3D:
		cur_xf = parent_xf * (node as Node3D).transform
	if node is MeshInstance3D:
		var mi := node as MeshInstance3D
		if mi.mesh != null:
			out.append({"mesh": mi.mesh, "xf": cur_xf, "name": mi.name})
	for ch in node.get_children():
		_collect_gltf_meshes(ch, cur_xf, out)

func _load_photoreal_mesh(
	res_path: String,
	target_size: Vector3,
	bottom_at_zero: bool,
	base_tint: Color = Color.WHITE,
	moss_amt: float = 0.30,
	pick_submesh_idx: int = -1,
	uniform_scale: bool = true,
	align_longest_z: bool = false,
	y_offset: float = 0.0,
	pick_name_substr: String = ""
) -> ArrayMesh:
	if not ResourceLoader.exists(res_path):
		return null
	var packed := load(res_path) as PackedScene
	if packed == null:
		return null
	var root_inst := packed.instantiate()
	var collected: Array = []
	_collect_gltf_meshes(root_inst, Transform3D.IDENTITY, collected)
	if collected.is_empty():
		root_inst.free()
		return null

	if pick_name_substr != "" and collected.size() > 1:
		var needle := pick_name_substr.to_lower()
		for ent_var in collected:
			var ent_d: Dictionary = ent_var
			if String(ent_d["name"]).to_lower().contains(needle):
				ent_d["xf"] = Transform3D((ent_d["xf"] as Transform3D).basis, Vector3.ZERO)
				collected = [ent_d]
				break
	elif pick_submesh_idx >= 0 and collected.size() > 1:
		collected.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
			var sa: Vector3 = (a["mesh"] as Mesh).get_aabb().size
			var sb: Vector3 = (b["mesh"] as Mesh).get_aabb().size
			return (sa.x * sa.y * sa.z) > (sb.x * sb.y * sb.z)
		)
		var picked: Dictionary = collected[pick_submesh_idx % collected.size()]
		# Center isolated submesh at its own origin rather than scene offset
		picked["xf"] = Transform3D((picked["xf"] as Transform3D).basis, Vector3.ZERO)
		collected = [picked]

	var min_p := Vector3(1e9, 1e9, 1e9)
	var max_p := Vector3(-1e9, -1e9, -1e9)
	for ent_var in collected:
		var ent: Dictionary = ent_var
		var m: Mesh = ent["mesh"]
		var xf: Transform3D = ent["xf"]
		for si in range(m.get_surface_count()):
			var arrays := m.surface_get_arrays(si)
			if arrays.is_empty():
				continue
			var verts: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
			for vi in range(verts.size()):
				var wp := xf * verts[vi]
				min_p = min_p.min(wp)
				max_p = max_p.max(wp)

	var aabb_size := max_p - min_p
	if aabb_size.length_squared() < 0.0001:
		root_inst.free()
		return null

	var pre_rot := Basis.IDENTITY
	if align_longest_z and aabb_size.x > aabb_size.z:
		pre_rot = Basis(Vector3.UP, PI * 0.5)
		var r_min := Vector3(1e9, 1e9, 1e9)
		var r_max := Vector3(-1e9, -1e9, -1e9)
		for cx_i in [min_p.x, max_p.x]:
			for cy_i in [min_p.y, max_p.y]:
				for cz_i in [min_p.z, max_p.z]:
					var rp := pre_rot * Vector3(cx_i, cy_i, cz_i)
					r_min = r_min.min(rp)
					r_max = r_max.max(rp)
		min_p = r_min
		max_p = r_max
		aabb_size = max_p - min_p

	var scale_v := Vector3.ONE
	if uniform_scale:
		var s_uni := target_size.y / maxf(0.001, aabb_size.y)
		if align_longest_z:
			s_uni = target_size.z / maxf(0.001, aabb_size.z)
		scale_v = Vector3(s_uni, s_uni, s_uni)
	else:
		scale_v = Vector3(
			target_size.x / maxf(0.001, aabb_size.x),
			target_size.y / maxf(0.001, aabb_size.y),
			target_size.z / maxf(0.001, aabb_size.z)
		)

	var center := (min_p + max_p) * 0.5
	var anchor := Vector3(center.x, min_p.y if bottom_at_zero else center.y, center.z)
	var fol_shader := load("res://shaders/foliage_wind.gdshader")
	var prop_shader := load("res://shaders/photoreal_prop.gdshader")
	var moss_tex := _load_tex("forest_albedo.png")

	var im := ImporterMesh.new()
	var total_tris := 0
	var s_out_idx := 0
	for ent_var in collected:
		var ent: Dictionary = ent_var
		var m: Mesh = ent["mesh"]
		var raw_xf: Transform3D = ent["xf"]
		var xf_rot := Transform3D(pre_rot, Vector3.ZERO) * raw_xf
		var nrm_basis := (Basis.from_scale(scale_v) * xf_rot.basis).inverse().transposed()
		var ent_name := String(ent["name"]).to_lower()

		for si in range(m.get_surface_count()):
			var arr := m.surface_get_arrays(si)
			if arr.is_empty():
				continue
			var src_v: PackedVector3Array = arr[Mesh.ARRAY_VERTEX]
			var out_v := PackedVector3Array()
			out_v.resize(src_v.size())
			for vi in range(src_v.size()):
				var p := (xf_rot * src_v[vi] - anchor) * scale_v
				p.y += y_offset
				out_v[vi] = p
			arr[Mesh.ARRAY_VERTEX] = out_v

			if arr[Mesh.ARRAY_NORMAL] is PackedVector3Array and (arr[Mesh.ARRAY_NORMAL] as PackedVector3Array).size() == src_v.size():
				var src_n: PackedVector3Array = arr[Mesh.ARRAY_NORMAL]
				var out_n := PackedVector3Array()
				out_n.resize(src_n.size())
				for vi in range(src_n.size()):
					out_n[vi] = (nrm_basis * src_n[vi]).normalized()
				arr[Mesh.ARRAY_NORMAL] = out_n

			if arr[Mesh.ARRAY_TANGENT] is PackedFloat32Array and (arr[Mesh.ARRAY_TANGENT] as PackedFloat32Array).size() == src_v.size() * 4:
				var src_t: PackedFloat32Array = arr[Mesh.ARRAY_TANGENT]
				var out_t := PackedFloat32Array()
				out_t.resize(src_t.size())
				var tan_basis := Basis.from_scale(scale_v) * xf_rot.basis
				var flip_sign := -1.0 if tan_basis.determinant() < 0.0 else 1.0
				var has_n := arr[Mesh.ARRAY_NORMAL] is PackedVector3Array and (arr[Mesh.ARRAY_NORMAL] as PackedVector3Array).size() == src_v.size()
				var out_n_ref: PackedVector3Array = arr[Mesh.ARRAY_NORMAL] if has_n else PackedVector3Array()
				for vi in range(src_v.size()):
					var bi := vi * 4
					var tv := tan_basis * Vector3(src_t[bi], src_t[bi + 1], src_t[bi + 2])
					if has_n:
						var nn := out_n_ref[vi]
						tv -= nn * tv.dot(nn)
					if tv.length_squared() > 1e-8:
						tv = tv.normalized()
					else:
						tv = Vector3(1.0, 0.0, 0.0)
					out_t[bi] = tv.x
					out_t[bi + 1] = tv.y
					out_t[bi + 2] = tv.z
					out_t[bi + 3] = src_t[bi + 3] * flip_sign
				arr[Mesh.ARRAY_TANGENT] = out_t

			var src_mat := m.surface_get_material(si)
			var mat_name := src_mat.resource_name.to_lower() if src_mat != null else ""
			var std_mat := src_mat as StandardMaterial3D
			var uses_alpha := std_mat != null and (std_mat.transparency == BaseMaterial3D.TRANSPARENCY_ALPHA or std_mat.transparency == BaseMaterial3D.TRANSPARENCY_ALPHA_SCISSOR or std_mat.alpha_scissor_threshold > 0.0)
			var is_foliage := uses_alpha or mat_name.contains("bough") or mat_name.contains("foliage") or mat_name.contains("leaves") or mat_name.contains("leaf") or mat_name.contains("fern") or mat_name.contains("shrub") or ent_name.contains("fern") or ent_name.contains("shrub")

			var sh_mat: ShaderMaterial = null
			if std_mat != null:
				if is_foliage:
					sh_mat = ShaderMaterial.new()
					sh_mat.shader = fol_shader
					sh_mat.set_shader_parameter("albedo_tex", std_mat.albedo_texture)
					sh_mat.set_shader_parameter("use_normal_tex", std_mat.normal_texture != null)
					if std_mat.normal_texture != null:
						sh_mat.set_shader_parameter("normal_tex", std_mat.normal_texture)
					sh_mat.set_shader_parameter("color_tint_strength", 0.62 if res_path.contains("pine") else 0.58)
					sh_mat.set_shader_parameter("alpha_cut", 0.36 if uses_alpha else 0.0)
					sh_mat.set_shader_parameter("luma_cut", 0.13 if res_path.contains("moss") else 0.0)
					var vit := Vector3(0.66, 0.84, 0.54)
					if res_path.contains("pine"):
						vit = Vector3(0.90, 0.94, 0.56) if base_tint.b < 0.80 else Vector3(0.68, 0.88, 0.62)
					elif res_path.contains("tree_small"):
						vit = Vector3(0.60, 0.74, 0.46)
					sh_mat.set_shader_parameter("foliage_vitality", vit)
					sh_mat.set_shader_parameter("wind_strength", 0.012 if res_path.contains("moss") else (0.09 if res_path.contains("fern") or res_path.contains("shrub") else 0.16))
					_photoreal_foliage_mats.append(sh_mat)
				else:
					var is_rock_prop := res_path.contains("rock") or res_path.contains("cliff") or res_path.contains("boulder")
					sh_mat = ShaderMaterial.new()
					sh_mat.shader = prop_shader
					sh_mat.set_shader_parameter("albedo_tex", std_mat.albedo_texture)
					sh_mat.set_shader_parameter("use_normal_tex", std_mat.normal_texture != null)
					if std_mat.normal_texture != null:
						sh_mat.set_shader_parameter("normal_tex", std_mat.normal_texture)
					var orm_tex := std_mat.roughness_texture
					sh_mat.set_shader_parameter("use_orm_tex", orm_tex != null)
					if orm_tex != null:
						sh_mat.set_shader_parameter("orm_tex", orm_tex)
					sh_mat.set_shader_parameter("use_ao_from_orm", std_mat.ao_texture != null)
					sh_mat.set_shader_parameter("moss_albedo", moss_tex)
					sh_mat.set_shader_parameter("moss_amount", moss_amt)
					sh_mat.set_shader_parameter("base_tint", Vector3(base_tint.r, base_tint.g, base_tint.b))
					sh_mat.set_shader_parameter("color_tint_strength", 0.28)
					sh_mat.set_shader_parameter("rock_desat", 0.78 if is_rock_prop else 0.0)
					sh_mat.set_shader_parameter("u_water_y", TerrainMath.WATER_Y)
					_photoreal_prop_mats.append(sh_mat)

			var s_mat: Material = sh_mat if sh_mat != null else src_mat
			im.add_surface(Mesh.PRIMITIVE_TRIANGLES, arr, [], {}, s_mat)
			if arr[Mesh.ARRAY_INDEX] is PackedInt32Array and (arr[Mesh.ARRAY_INDEX] as PackedInt32Array).size() > 0:
				total_tris += (arr[Mesh.ARRAY_INDEX] as PackedInt32Array).size() / 3
			else:
				total_tris += out_v.size() / 3
			s_out_idx += 1

	root_inst.free()
	if s_out_idx == 0:
		return null
	if total_tris > 800:
		im.generate_lods(deg_to_rad(25.0), deg_to_rad(60.0), [])
	var out_mesh := im.get_mesh()
	if out_mesh == null or out_mesh.get_surface_count() != s_out_idx:
		return null
	photoreal_loaded_count += 1
	return out_mesh

func _load_tex(name: String) -> Texture2D:
	return load("res://assets/textures/" + name)

func _init_materials() -> void:
	var fol_shader := load("res://shaders/foliage_wind.gdshader")
	var grass_shader := load("res://shaders/grass_wind.gdshader")

	spruce_foliage_mat = ShaderMaterial.new()
	spruce_foliage_mat.shader = fol_shader
	spruce_foliage_mat.set_shader_parameter("albedo_tex", _load_tex("spruce_bough_albedo.png"))
	spruce_foliage_mat.set_shader_parameter("normal_tex", _load_tex("spruce_bough_normal.png"))
	spruce_foliage_mat.set_shader_parameter("wind_strength", 0.15)

	pine_foliage_mat = ShaderMaterial.new()
	pine_foliage_mat.shader = fol_shader
	pine_foliage_mat.set_shader_parameter("albedo_tex", _load_tex("pine_cluster_albedo.png"))
	pine_foliage_mat.set_shader_parameter("normal_tex", _load_tex("pine_cluster_normal.png"))
	pine_foliage_mat.set_shader_parameter("wind_strength", 0.14)

	ash_foliage_mat = ShaderMaterial.new()
	ash_foliage_mat.shader = fol_shader
	ash_foliage_mat.set_shader_parameter("albedo_tex", _load_tex("ash_branch_albedo.png"))
	ash_foliage_mat.set_shader_parameter("normal_tex", _load_tex("ash_branch_normal.png"))
	ash_foliage_mat.set_shader_parameter("wind_strength", 0.22)

	fern_mat = ShaderMaterial.new()
	fern_mat.shader = fol_shader
	fern_mat.set_shader_parameter("albedo_tex", _load_tex("fern_frond_albedo.png"))
	fern_mat.set_shader_parameter("normal_tex", _load_tex("fern_frond_normal.png"))
	fern_mat.set_shader_parameter("wind_strength", 0.10)

	grass_mat = ShaderMaterial.new()
	grass_mat.shader = grass_shader
	grass_mat.set_shader_parameter("albedo_tex", _load_tex("grass_clump_albedo.png"))
	grass_mat.set_shader_parameter("normal_tex", _load_tex("grass_clump_normal.png"))
	grass_mat.set_shader_parameter("fade_start", 60.0)
	grass_mat.set_shader_parameter("fade_end", 98.0)

	var wf_img := Image.create(2, 2, false, Image.FORMAT_RGBA8)
	wf_img.fill(Color.WHITE)
	var wf_nrm := Image.create(2, 2, false, Image.FORMAT_RGB8)
	wf_nrm.fill(Color(0.5, 0.5, 1.0))
	wildflower_mat = ShaderMaterial.new()
	wildflower_mat.shader = grass_shader
	wildflower_mat.set_shader_parameter("albedo_tex", ImageTexture.create_from_image(wf_img))
	wildflower_mat.set_shader_parameter("normal_tex", ImageTexture.create_from_image(wf_nrm))
	wildflower_mat.set_shader_parameter("fade_start", 58.0)
	wildflower_mat.set_shader_parameter("fade_end", 92.0)
	wildflower_mat.set_shader_parameter("wind_strength", 0.20)
	wildflower_mat.set_shader_parameter("u_petal_preserve", 1.0)

	reed_mat = ShaderMaterial.new()
	reed_mat.shader = grass_shader
	reed_mat.set_shader_parameter("albedo_tex", _load_tex("reed_albedo.png"))
	reed_mat.set_shader_parameter("normal_tex", _load_tex("reed_normal.png"))
	reed_mat.set_shader_parameter("fade_start", 65.0)
	reed_mat.set_shader_parameter("fade_end", 105.0)
	reed_mat.set_shader_parameter("wind_strength", 0.28)

	var sp_orm := _load_tex("spruce_bark_orm.png")
	spruce_bark_mat = StandardMaterial3D.new()
	spruce_bark_mat.albedo_texture = _load_tex("spruce_bark_albedo.png")
	spruce_bark_mat.normal_enabled = true
	spruce_bark_mat.normal_texture = _load_tex("spruce_bark_normal.png")
	spruce_bark_mat.ao_enabled = true
	spruce_bark_mat.ao_texture = sp_orm
	spruce_bark_mat.ao_texture_channel = BaseMaterial3D.TEXTURE_CHANNEL_RED
	spruce_bark_mat.roughness_texture = sp_orm
	spruce_bark_mat.roughness_texture_channel = BaseMaterial3D.TEXTURE_CHANNEL_GREEN
	spruce_bark_mat.normal_scale = 1.25
	spruce_bark_mat.roughness = 0.94
	spruce_bark_mat.uv1_scale = Vector3(2.0, 4.0, 1.0)

	var pn_orm := _load_tex("pine_bark_orm.png")
	pine_bark_mat = StandardMaterial3D.new()
	pine_bark_mat.albedo_texture = _load_tex("pine_bark_albedo.png")
	pine_bark_mat.normal_enabled = true
	pine_bark_mat.normal_texture = _load_tex("pine_bark_normal.png")
	pine_bark_mat.ao_enabled = true
	pine_bark_mat.ao_texture = pn_orm
	pine_bark_mat.ao_texture_channel = BaseMaterial3D.TEXTURE_CHANNEL_RED
	pine_bark_mat.roughness_texture = pn_orm
	pine_bark_mat.roughness_texture_channel = BaseMaterial3D.TEXTURE_CHANNEL_GREEN
	pine_bark_mat.normal_scale = 1.3
	pine_bark_mat.roughness = 0.92
	pine_bark_mat.uv1_scale = Vector3(2.0, 3.5, 1.0)

	var br_orm := _load_tex("birch_bark_orm.png")
	birch_bark_mat = StandardMaterial3D.new()
	birch_bark_mat.albedo_color = Color(0.56, 0.53, 0.47)
	birch_bark_mat.albedo_texture = _load_tex("birch_bark_albedo.png")
	birch_bark_mat.normal_enabled = true
	birch_bark_mat.normal_texture = _load_tex("birch_bark_normal.png")
	birch_bark_mat.ao_enabled = true
	birch_bark_mat.ao_texture = br_orm
	birch_bark_mat.ao_texture_channel = BaseMaterial3D.TEXTURE_CHANNEL_RED
	birch_bark_mat.roughness_texture = br_orm
	birch_bark_mat.roughness_texture_channel = BaseMaterial3D.TEXTURE_CHANNEL_GREEN
	birch_bark_mat.roughness = 0.88
	birch_bark_mat.uv1_scale = Vector3(2.0, 3.5, 1.0)

	snag_bark_mat = StandardMaterial3D.new()
	snag_bark_mat.albedo_color = Color(0.58, 0.56, 0.52)
	snag_bark_mat.normal_enabled = true
	snag_bark_mat.normal_texture = _load_tex("spruce_bark_normal.png")
	snag_bark_mat.roughness = 0.95

	mossy_rock_mat = ShaderMaterial.new()
	mossy_rock_mat.shader = load("res://shaders/mossy_rock.gdshader")
	mossy_rock_mat.set_shader_parameter("rock_albedo", _load_tex("rock_albedo.png"))
	mossy_rock_mat.set_shader_parameter("rock_normal", _load_tex("rock_normal.png"))
	mossy_rock_mat.set_shader_parameter("rock_orm", _load_tex("rock_orm.png"))
	mossy_rock_mat.set_shader_parameter("moss_albedo", _load_tex("forest_albedo.png"))
	mossy_rock_mat.set_shader_parameter("moss_normal", _load_tex("forest_normal.png"))
	mossy_rock_mat.set_shader_parameter("moss_orm", _load_tex("forest_orm.png"))

	var aquatic_shader := load("res://shaders/aquatic_flora.gdshader")
	aquatic_flora_mat = ShaderMaterial.new()
	aquatic_flora_mat.shader = aquatic_shader
	aquatic_flora_mat.set_shader_parameter("u_is_floating", false)

	lily_mat = ShaderMaterial.new()
	lily_mat.shader = aquatic_shader
	lily_mat.set_shader_parameter("u_is_floating", true)

	impostor_mat = ShaderMaterial.new()
	impostor_mat.shader = load("res://shaders/tree_impostor.gdshader")
	impostor_mat.set_shader_parameter("albedo_tex", _make_spruce_impostor_texture())

func update_time(elapsed: float) -> void:
	update_weather(elapsed, {"wind_time": elapsed, "wind_level": 1.0, "cloud_cover": 0.30, "wetness": 0.0, "snow_cover": 0.0})

func update_weather(elapsed: float, weather_state: Dictionary, player_feet_pos: Vector3 = Vector3(0.0, -999.0, 0.0)) -> void:
	var wind_time := float(weather_state.get("wind_time", elapsed))
	var wind_level := float(weather_state.get("wind_level", 1.0))
	var cloud_cover := float(weather_state.get("cloud_cover", 0.30))
	var wetness := float(weather_state.get("wetness", 0.0))
	var snow_cover := float(weather_state.get("snow_cover", 0.0))
	var cloud_strength := clampf(0.32 + cloud_cover * 0.52, 0.25, 0.88)

	aquatic_flora_mat.set_shader_parameter("u_time", elapsed)
	aquatic_flora_mat.set_shader_parameter("u_wind_strength", wind_level)
	lily_mat.set_shader_parameter("u_time", elapsed)
	lily_mat.set_shader_parameter("u_wind_strength", wind_level)

	var fol_mats := [
		[spruce_foliage_mat, 0.15],
		[pine_foliage_mat, 0.14],
		[ash_foliage_mat, 0.22],
		[fern_mat, 0.10]
	]
	for entry_var in fol_mats:
		var entry: Array = entry_var
		var mat: ShaderMaterial = entry[0]
		var base_w := float(entry[1])
		mat.set_shader_parameter("u_time", elapsed)
		mat.set_shader_parameter("u_wind_time", wind_time)
		mat.set_shader_parameter("wind_strength", base_w * wind_level)
		mat.set_shader_parameter("u_cloud_strength", cloud_strength)
		mat.set_shader_parameter("u_wetness", wetness)
		mat.set_shader_parameter("u_snow_cover", snow_cover)
		mat.set_shader_parameter("u_player_pos", player_feet_pos)

	for g_pair_var in [[grass_mat, 0.24], [wildflower_mat, 0.20], [reed_mat, 0.28]]:
		var g_pair: Array = g_pair_var
		var g_mat: ShaderMaterial = g_pair[0]
		g_mat.set_shader_parameter("u_wind_time", wind_time)
		g_mat.set_shader_parameter("wind_strength", float(g_pair[1]) * wind_level)
		g_mat.set_shader_parameter("u_wetness", wetness)
		g_mat.set_shader_parameter("u_snow_cover", snow_cover)
		g_mat.set_shader_parameter("u_player_pos", player_feet_pos)

	mossy_rock_mat.set_shader_parameter("u_wetness", wetness)
	mossy_rock_mat.set_shader_parameter("u_snow_cover", snow_cover)

	if impostor_mat != null:
		impostor_mat.set_shader_parameter("u_time", elapsed)
		impostor_mat.set_shader_parameter("u_cloud_strength", cloud_strength)
		impostor_mat.set_shader_parameter("u_snow_cover", snow_cover)

	for pr_fmat in _photoreal_foliage_mats:
		pr_fmat.set_shader_parameter("u_time", elapsed)
		pr_fmat.set_shader_parameter("u_wind_time", wind_time)
		pr_fmat.set_shader_parameter("wind_strength", 0.14 * wind_level)
		pr_fmat.set_shader_parameter("u_cloud_strength", cloud_strength)
		pr_fmat.set_shader_parameter("u_wetness", wetness)
		pr_fmat.set_shader_parameter("u_snow_cover", snow_cover)
		pr_fmat.set_shader_parameter("u_player_pos", player_feet_pos)

	for pr_pmat in _photoreal_prop_mats:
		pr_pmat.set_shader_parameter("u_time", elapsed)
		pr_pmat.set_shader_parameter("u_cloud_strength", cloud_strength)
		pr_pmat.set_shader_parameter("u_wetness", wetness)
		pr_pmat.set_shader_parameter("u_snow_cover", snow_cover)

	spruce_bark_mat.roughness = lerpf(0.94, 0.52, wetness)
	pine_bark_mat.roughness = lerpf(0.92, 0.50, wetness)
	birch_bark_mat.roughness = lerpf(0.88, 0.48, wetness)
	snag_bark_mat.roughness = lerpf(0.95, 0.55, wetness)

func _make_tree_xform(x: float, y: float, z: float, yaw: float, sx: float, sy: float, sz: float, tilt_x: float, tilt_z: float, sink: float) -> Transform3D:
	var b := Basis().rotated(Vector3.UP, yaw).rotated(Vector3.RIGHT, tilt_x).rotated(Vector3.FORWARD, tilt_z).scaled(Vector3(sx, sy, sz))
	return Transform3D(b, Vector3(x, y - sink, z))

func _make_obb_spec(xf: Transform3D, half_lx: float, half_lz: float, top_y: float, hit: String, climbable: bool) -> Dictionary:
	var ax := Vector2(xf.basis.x.x, xf.basis.x.z)
	ax = Vector2.RIGHT if ax.length_squared() < 0.0001 else ax.normalized()
	var az := Vector2(xf.basis.z.x, xf.basis.z.z)
	az = az - ax * az.dot(ax)
	if az.length_squared() < 0.0001:
		az = Vector2(-ax.y, ax.x)
	else:
		az = az.normalized()
	return {
		"kind": "obb",
		"cx": xf.origin.x,
		"cz": xf.origin.z,
		"rx": ax.x,
		"rz": ax.y,
		"fx": az.x,
		"fz": az.y,
		"hx": half_lx,
		"hz": half_lz,
		"top_y": top_y,
		"hit": hit,
		"climbable": climbable
	}

func _resolve_circle_vs_obb(p: Vector2, c_entry: Dictionary, pr: float) -> Dictionary:
	var dx := p.x - float(c_entry["cx"])
	var dz := p.y - float(c_entry["cz"])
	var rx := float(c_entry["rx"])
	var rz := float(c_entry["rz"])
	var fx := float(c_entry["fx"])
	var fz := float(c_entry["fz"])
	var hx := float(c_entry["hx"])
	var hz := float(c_entry["hz"])
	var lx := dx * rx + dz * rz
	var lz := dx * fx + dz * fz
	var clx := clampf(lx, -hx, hx)
	var clz := clampf(lz, -hz, hz)
	var dlx := lx - clx
	var dlz := lz - clz
	var d2 := dlx * dlx + dlz * dlz
	var inside_rect := absf(lx) <= hx and absf(lz) <= hz
	if d2 >= pr * pr and not inside_rect:
		return {"hit": false, "inside": false, "pos": p}
	var push_local := Vector2.ZERO
	if not inside_rect and d2 > 0.00001:
		var d := sqrt(d2)
		var push := pr - d
		push_local = Vector2(dlx / d * push, dlz / d * push)
	else:
		var pen_x := (hx + pr) - absf(lx)
		var pen_z := (hz + pr) - absf(lz)
		if pen_x < pen_z:
			push_local = Vector2((1.0 if lx >= 0.0 else -1.0) * pen_x, 0.0)
		else:
			push_local = Vector2(0.0, (1.0 if lz >= 0.0 else -1.0) * pen_z)
	var world_push := Vector2(rx * push_local.x + fx * push_local.y, rz * push_local.x + fz * push_local.y)
	return {"hit": true, "inside": inside_rect, "pos": p + world_push}

func _colliders_in_reach(pos: Vector2, reach: float) -> Array:
	var cx0 := clampi(int((pos.x - reach + _half_world) / _chunk_span), 0, SPATIAL_CHUNKS - 1)
	var cx1 := clampi(int((pos.x + reach + _half_world) / _chunk_span), 0, SPATIAL_CHUNKS - 1)
	var cz0 := clampi(int((pos.y - reach + _half_world) / _chunk_span), 0, SPATIAL_CHUNKS - 1)
	var cz1 := clampi(int((pos.y + reach + _half_world) / _chunk_span), 0, SPATIAL_CHUNKS - 1)

	var nearby: Array = []
	for cz in range(cz0, cz1 + 1):
		for cx in range(cx0, cx1 + 1):
			var bucket: Array = collider_chunks[cz * SPATIAL_CHUNKS + cx]
			for c_var in bucket:
				nearby.append(c_var)
	return nearby

# Colliders that can touch anything within COL_MARGIN_M of the 8 m cell around pos.
# The chunks are hundreds of metres wide on the real maps, too many colliders to scan on every step.
func _colliders_near(pos: Vector2) -> Array:
	var key := Vector2i((pos / COL_CELL_M).floor())
	if _col_cells.has(key):
		return _col_cells[key]
	var center := (Vector2(key) + Vector2(0.5, 0.5)) * COL_CELL_M
	var cell_r := COL_CELL_M * 0.7072 + COL_MARGIN_M
	var out: Array = []
	for col_var in _colliders_in_reach(center, cell_r + 10.5):
		var col: Dictionary = col_var
		var is_obb := String(col["kind"]) == "obb"
		var c := Vector2(float(col["cx"]), float(col["cz"])) if is_obb else Vector2(float(col["x"]), float(col["z"]))
		var r := Vector2(float(col["hx"]), float(col["hz"])).length() if is_obb else float(col["r"])
		if center.distance_to(c) <= cell_r + r:
			out.append(col)
	if _col_cells.size() > 4096:
		_col_cells.clear()
	_col_cells[key] = out
	return out

func resolve_player_movement(pos: Vector2, feet_y: float, player_radius: float) -> Dictionary:
	if player_radius < COL_MARGIN_M:
		var res := _resolve_against(_colliders_near(pos), pos, feet_y, player_radius)
		if float(res["max_push"]) + player_radius < COL_MARGIN_M:
			return res
	# Pushed out of the cell's margin: use every collider around
	return _resolve_against(_colliders_in_reach(pos, player_radius + 10.5), pos, feet_y, player_radius)

func _resolve_against(nearby: Array, pos: Vector2, feet_y: float, player_radius: float) -> Dictionary:
	var cur := pos
	var max_push := 0.0
	var support_y := -9999.0
	var hit_kind := ""
	var brush_drag := 0.0

	for _pass in range(8):
		for c_var in nearby:
			var col: Dictionary = c_var
			if not day0_peek and not (col["cleared"] as Dictionary).is_empty():
				continue
			var kind := String(col["kind"])
			var top_y := float(col["top_y"])
			var climbable := bool(col["climbable"])
			if kind == "brush":
				if _pass == 0:
					var br := float(col["r"]) + player_radius * 0.6
					var d := cur.distance_to(Vector2(float(col["x"]), float(col["z"])))
					if d < br:
						brush_drag = maxf(brush_drag, clampf(1.0 - d / br, 0.25, 1.0))
				continue
			if kind == "cyl":
				var cpos := Vector2(float(col["x"]), float(col["z"]))
				var min_d := float(col["r"]) + player_radius
				var dv := cur - cpos
				var d2 := dv.length_squared()
				if climbable and feet_y >= top_y - 0.28:
					var rim_r := float(col["r"]) + player_radius * 0.35
					if d2 <= rim_r * rim_r:
						support_y = maxf(support_y, top_y)
					continue
				if d2 < min_d * min_d:
					var d := sqrt(d2)
					var push_dir := Vector2(1.0, 0.0) if d < 0.001 else (dv / d)
					cur = cpos + push_dir * min_d
					max_push = maxf(max_push, cur.distance_to(pos))
					hit_kind = String(col["hit"])
			elif kind == "obb":
				if climbable and feet_y >= top_y - 0.28:
					var dx := cur.x - float(col["cx"])
					var dz := cur.y - float(col["cz"])
					var lx := dx * float(col["rx"]) + dz * float(col["rz"])
					var lz := dx * float(col["fx"]) + dz * float(col["fz"])
					if absf(lx) <= float(col["hx"]) + player_radius * 0.35 and absf(lz) <= float(col["hz"]) + player_radius * 0.35:
						support_y = maxf(support_y, top_y)
					continue
				var obb_res := _resolve_circle_vs_obb(cur, col, player_radius)
				if bool(obb_res["hit"]):
					cur = obb_res["pos"]
					max_push = maxf(max_push, cur.distance_to(pos))
					hit_kind = String(col["hit"])

	return {
		"pos": cur,
		"support_y": support_y,
		"hit_kind": hit_kind,
		"brush_drag": brush_drag,
		"max_push": max_push
	}

func find_climbable_rock_ahead(pos: Vector2, feet_y: float, fwd_2d: Vector2, max_dist: float = 1.75) -> Dictionary:
	var reach := max_dist + 10.5
	var cx0 := clampi(int((pos.x - reach + _half_world) / _chunk_span), 0, SPATIAL_CHUNKS - 1)
	var cx1 := clampi(int((pos.x + reach + _half_world) / _chunk_span), 0, SPATIAL_CHUNKS - 1)
	var cz0 := clampi(int((pos.y - reach + _half_world) / _chunk_span), 0, SPATIAL_CHUNKS - 1)
	var cz1 := clampi(int((pos.y + reach + _half_world) / _chunk_span), 0, SPATIAL_CHUNKS - 1)

	var fwd := Vector2(0.0, -1.0) if fwd_2d.length_squared() < 0.001 else fwd_2d.normalized()
	var best := {"ok": false}
	var best_d := 999.0

	for cz in range(cz0, cz1 + 1):
		for cx in range(cx0, cx1 + 1):
			var bucket: Array = collider_chunks[cz * SPATIAL_CHUNKS + cx]
			for col_var in bucket:
				var col: Dictionary = col_var
				if not day0_peek and not (col["cleared"] as Dictionary).is_empty():
					continue
				var hit := String(col["hit"])
				if hit != "rock" and hit != "cliff":
					continue
				var top_y := float(col["top_y"])
				if top_y <= feet_y + 0.55:
					continue
				var kind := String(col["kind"])
				var surf_dist := 999.0
				var norm := Vector2.ZERO
				if kind == "cyl":
					var cpos := Vector2(float(col["x"]), float(col["z"]))
					var dv := pos - cpos
					var cd := dv.length()
					surf_dist = cd - float(col["r"])
					norm = Vector2(0.0, 1.0) if cd < 0.001 else (dv / cd)
				elif kind == "obb":
					var dx := pos.x - float(col["cx"])
					var dz := pos.y - float(col["cz"])
					var rx := float(col["rx"])
					var rz := float(col["rz"])
					var fx := float(col["fx"])
					var fz := float(col["fz"])
					var hx := float(col["hx"])
					var hz := float(col["hz"])
					var lx := dx * rx + dz * rz
					var lz := dx * fx + dz * fz
					var dlx := lx - clampf(lx, -hx, hx)
					var dlz := lz - clampf(lz, -hz, hz)
					surf_dist = sqrt(dlx * dlx + dlz * dlz)
					if surf_dist > 0.001:
						norm = Vector2(rx * dlx + fx * dlz, rz * dlx + fz * dlz).normalized()
					else:
						var pen_x := hx - absf(lx)
						var pen_z := hz - absf(lz)
						if pen_x < pen_z:
							var sx := 1.0 if lx >= 0.0 else -1.0
							norm = Vector2(rx * sx, rz * sx).normalized()
						else:
							var sz := 1.0 if lz >= 0.0 else -1.0
							norm = Vector2(fx * sz, fz * sz).normalized()
				else:
					continue

				if surf_dist > max_dist or surf_dist >= best_d:
					continue
				var dir_to_rock := -norm
				if dir_to_rock.dot(fwd) < 0.25 and surf_dist > 0.90:
					continue
				best_d = surf_dist
				best = {
					"ok": true,
					"is_obs": true,
					"normal": norm,
					"top_y": top_y,
					"dist": surf_dist,
					"col": col
				}
	return best

func find_sample_obstacle(hit_type: String, min_top_above_ground: float = 0.9, terrain: TerrainSystem = null) -> Dictionary:
	var fallback: Dictionary = {}
	for bucket_var in collider_chunks:
		var bucket: Array = bucket_var
		for col_var in bucket:
			var col: Dictionary = col_var
			if String(col["hit"]) != hit_type or String(col["kind"]) != "cyl":
				continue
			if not day0_peek and not (col["cleared"] as Dictionary).is_empty():
				continue
			var cx := float(col["x"])
			var cz := float(col["z"])
			var r := float(col["r"])
			var core_slope_ok := true
			if terrain != null:
				var gy := terrain.get_terrain_height(cx, cz)
				if float(col["top_y"]) - gy < min_top_above_ground:
					continue
				if terrain.get_terrain_slope_deg(cx, cz) > 18.0 or terrain.get_terrain_slope_deg(cx + r + 2.4, cz) > 20.0:
					continue
				if terrain.is_water_at(cx + r + 2.4, cz) or terrain.is_water_at(cx, cz):
					continue
				core_slope_ok = (absf(cx) < 220.0 and absf(cz) < 220.0 and terrain.get_terrain_slope_deg(cx, cz) <= 13.0 and terrain.get_terrain_slope_deg(cx + r + 2.4, cz) <= 15.0)
			var clear_path := true
			for step_d in [1.2, 2.2, 3.0]:
				var probe := resolve_player_movement(Vector2(cx + r + step_d, cz), terrain.get_terrain_height(cx + r + step_d, cz) if terrain != null else 10.0, 0.52)
				if String(probe["hit_kind"]) != "":
					clear_path = false
					break
			if not clear_path:
				continue
			if bool(col["climbable"]):
				var top_probe := resolve_player_movement(Vector2(cx, cz), float(col["top_y"]) + 0.15, 0.45)
				if String(top_probe["hit_kind"]) != "":
					continue
			var res := {"x": cx, "z": cz, "r": r, "top_y": float(col["top_y"])}
			if core_slope_ok:
				return res
			if fallback.is_empty():
				fallback = res
	return fallback

func get_sunny_boulder_spots(terrain: TerrainSystem, max_spots: int = 80) -> Array:
	var out: Array = []
	for bucket_var in collider_chunks:
		var bucket: Array = bucket_var
		for col_var in bucket:
			var col: Dictionary = col_var
			if String(col["hit"]) != "rock" or String(col["kind"]) != "cyl":
				continue
			if not day0_peek and not (col["cleared"] as Dictionary).is_empty():
				continue
			var cx := float(col["x"])
			var cz := float(col["z"])
			var r := float(col["r"])
			if not col.has("cap_pos"):
				continue
			var cap_p: Vector3 = col["cap_pos"]
			var th := terrain.get_terrain_height(cap_p.x, cap_p.z)
			if cap_p.y < th + 0.40 or cap_p.y > 19.5:
				continue
			if terrain.is_water_at(cx, cz) or terrain.get_terrain_slope_deg(cx, cz) >= 20.0:
				continue
			var tree_probe := resolve_player_movement(Vector2(cap_p.x, cap_p.z), th + 0.5, 5.5)
			if String(tree_probe["hit_kind"]) == "tree":
				continue
			var view_probe := resolve_player_movement(Vector2(cap_p.x + 2.8, cap_p.z + 2.8), th + 0.5, 2.2)
			if String(view_probe["hit_kind"]) == "tree":
				continue
			out.append({"x": cap_p.x, "y": cap_p.y, "z": cap_p.z, "r": r})
			if out.size() >= max_spots:
				return out
	return out

func max_rock_penetration(pos: Vector2, feet_y: float, player_radius: float) -> float:
	var max_pen := 0.0
	var reach := player_radius + 10.5
	var cx0 := clampi(int((pos.x - reach + _half_world) / _chunk_span), 0, SPATIAL_CHUNKS - 1)
	var cx1 := clampi(int((pos.x + reach + _half_world) / _chunk_span), 0, SPATIAL_CHUNKS - 1)
	var cz0 := clampi(int((pos.y - reach + _half_world) / _chunk_span), 0, SPATIAL_CHUNKS - 1)
	var cz1 := clampi(int((pos.y + reach + _half_world) / _chunk_span), 0, SPATIAL_CHUNKS - 1)

	for cz in range(cz0, cz1 + 1):
		for cx in range(cx0, cx1 + 1):
			var bucket: Array = collider_chunks[cz * SPATIAL_CHUNKS + cx]
			for c_var in bucket:
				var col: Dictionary = c_var
				if not day0_peek and not (col["cleared"] as Dictionary).is_empty():
					continue
				var hit := String(col["hit"])
				if hit != "rock" and hit != "cliff":
					continue
				var top_y := float(col["top_y"])
				if bool(col["climbable"]) and feet_y >= top_y - 0.32:
					continue
				var kind := String(col["kind"])
				if kind == "cyl":
					var d := pos.distance_to(Vector2(float(col["x"]), float(col["z"])))
					var min_d := float(col["r"]) + player_radius
					if d < min_d:
						max_pen = maxf(max_pen, min_d - d)
				elif kind == "obb":
					var dx := pos.x - float(col["cx"])
					var dz := pos.y - float(col["cz"])
					var lx := dx * float(col["rx"]) + dz * float(col["rz"])
					var lz := dx * float(col["fx"]) + dz * float(col["fz"])
					var hx := float(col["hx"])
					var hz := float(col["hz"])
					var clx := clampf(lx, -hx, hx)
					var clz := clampf(lz, -hz, hz)
					var dlx := lx - clx
					var dlz := lz - clz
					var d := sqrt(dlx * dlx + dlz * dlz)
					if absf(lx) <= hx and absf(lz) <= hz:
						var pen := minf((hx + player_radius) - absf(lx), (hz + player_radius) - absf(lz))
						max_pen = maxf(max_pen, pen)
					elif d < player_radius:
						max_pen = maxf(max_pen, player_radius - d)
	return max_pen

func find_sample_cliff_wall(terrain: TerrainSystem = null) -> Dictionary:
	var best_ironwall: Dictionary = {}
	var best_score := -9999.0
	var fallback: Dictionary = {}
	for bucket_var in collider_chunks:
		var bucket: Array = bucket_var
		for c_var in bucket:
			var col: Dictionary = c_var
			if String(col["hit"]) != "cliff" or String(col["kind"]) != "obb":
				continue
			if not day0_peek and not (col["cleared"] as Dictionary).is_empty():
				continue
			var cx := float(col["cx"])
			var cz := float(col["cz"])
			var fx := float(col["fx"])
			var fz := float(col["fz"])
			var hx := float(col["hx"])
			var hz := float(col["hz"])
			var probe := Vector2(cx + fx * (hz + 1.35), cz + fz * (hz + 1.35))
			var approach_probe := Vector2(cx + fx * (hz + 1.85), cz + fz * (hz + 1.85))
			var wall_rise := 4.0
			var back_rise := 2.0
			if terrain != null:
				if terrain.is_water_at(probe.x, probe.y) or terrain.is_water_at(approach_probe.x, approach_probe.y):
					continue
				if terrain.get_terrain_slope_deg(approach_probe.x, approach_probe.y) > 31.0 or terrain.get_terrain_slope_deg(probe.x, probe.y) > 32.0:
					continue
				var gy := terrain.get_terrain_height(probe.x, probe.y)
				var approach_gy := terrain.get_terrain_height(approach_probe.x, approach_probe.y)
				wall_rise = float(col["top_y"]) - maxf(gy, approach_gy)
				if wall_rise < 3.2:
					continue
				var pr := resolve_player_movement(approach_probe, approach_gy, 0.55)
				if String(pr["hit_kind"]) != "":
					continue
				var pr_front := resolve_player_movement(probe, gy, 0.45)
				if String(pr_front["hit_kind"]) != "":
					continue
				var back_probe := Vector2(cx - fx * (hz + 1.2), cz - fz * (hz + 1.2))
				back_rise = terrain.get_terrain_height(back_probe.x, back_probe.y) - approach_gy
			var out := {
				"cx": cx,
				"cz": cz,
				"rx": float(col["rx"]),
				"rz": float(col["rz"]),
				"fx": fx,
				"fz": fz,
				"hx": hx,
				"hz": hz,
				"top_y": float(col["top_y"])
			}
			if cx >= -95.0 and cx <= -45.0 and cz >= -50.0 and cz <= 10.0:
				if hx >= 3.6 and back_rise >= 1.6:
					var score := wall_rise + minf(hx, 6.0) * 0.6 + back_rise * 0.5
					if score > best_score:
						best_score = score
						best_ironwall = out
				if fallback.is_empty():
					fallback = out
			elif fallback.is_empty():
				fallback = out
	return best_ironwall if not best_ironwall.is_empty() else fallback

func _chunk_idx(x: float, z: float) -> int:
	var cx := clampi(int((x + _half_world) / _chunk_span), 0, SPATIAL_CHUNKS - 1)
	var cz := clampi(int((z + _half_world) / _chunk_span), 0, SPATIAL_CHUNKS - 1)
	return cz * SPATIAL_CHUNKS + cx

func _count_total(buckets: Array) -> int:
	var t := 0
	for b in buckets:
		t += (b as Array).size()
	return t

func _is_outer_clear(x: float, z: float, caves: CaveSystem) -> bool:
	if caves != null and caves.is_near_portal(x, z, 11.5):
		return true
	if Vector2(x + 285.0, z - 115.0).length() < 16.5:
		return true
	if Vector2(x + 155.0, z - 275.0).length() < 23.0:
		return true
	if Vector2(x - 295.0, z - 72.0).length() < 15.0:
		return true
	return false

func _prune_caves_and_monuments(paired_specs: Array, other_groups: Array, caves: CaveSystem) -> void:
	if caves == null:
		return
	for sp_var in paired_specs:
		var bkts: Array = (sp_var as Dictionary)["buckets"]
		for b_var in bkts:
			var bkt: Array = b_var
			for i in range(bkt.size() - 1, -1, -1):
				var it: Dictionary = bkt[i]
				if caves.is_near_portal(float(it["x"]), float(it["z"]), 10.5):
					bkt.remove_at(i)
	for grp_var in other_groups:
		var grp: Array = grp_var
		for b_var in grp:
			var bkt: Array = b_var
			for i in range(bkt.size() - 1, -1, -1):
				var it: Dictionary = bkt[i]
				if caves.is_near_portal(float(it["x"]), float(it["z"]), 9.5):
					bkt.remove_at(i)

func _prune_trees_overlapping_rocks(paired_specs: Array, b_snags_a: Array, b_snags_b: Array, rock_bucket_groups: Array) -> void:
	var chunk_count := SPATIAL_CHUNKS * SPATIAL_CHUNKS
	var rock_pos := _empty_buckets(chunk_count)
	for grp_var in rock_bucket_groups:
		var grp: Array = grp_var
		for b_var in grp:
			var bkt: Array = b_var
			for it_var in bkt:
				var it: Dictionary = it_var
				var col_spec: Dictionary = it.get("col_spec", {})
				if col_spec.is_empty():
					continue
				var r := float(col_spec["r"]) if String(col_spec.get("kind", "")) == "cyl" else maxf(float(col_spec.get("hx", 0.0)), float(col_spec.get("hz", 0.0)))
				var c := _chunk_idx(float(it["x"]), float(it["z"]))
				(rock_pos[c] as Array).append({"x": float(it["x"]), "z": float(it["z"]), "r": r})

	for c in range(chunk_count):
		(_tree_positions[c] as Array).clear()

	var all_tree_groups: Array = []
	for sp_var in paired_specs:
		all_tree_groups.append((sp_var as Dictionary)["buckets"])
	all_tree_groups.append(b_snags_a)
	all_tree_groups.append(b_snags_b)

	var kept := 0
	for grp_var in all_tree_groups:
		var grp: Array = grp_var
		for c in range(chunk_count):
			var bkt: Array = grp[c]
			var cx := c % SPATIAL_CHUNKS
			var cz := c / SPATIAL_CHUNKS
			for i in range(bkt.size() - 1, -1, -1):
				var it: Dictionary = bkt[i]
				var tx := float(it["x"])
				var tz := float(it["z"])
				var col_spec: Dictionary = it.get("col_spec", {})
				var tr := float(col_spec.get("r", 0.5))
				var hit_rock := false
				for oz in range(maxi(0, cz - 1), mini(SPATIAL_CHUNKS - 1, cz + 1) + 1):
					for ox in range(maxi(0, cx - 1), mini(SPATIAL_CHUNKS - 1, cx + 1) + 1):
						var rbkt: Array = rock_pos[oz * SPATIAL_CHUNKS + ox]
						for r_var in rbkt:
							var rk: Dictionary = r_var
							var min_d := tr + float(rk["r"]) + 0.55
							var dx := tx - float(rk["x"])
							var dz := tz - float(rk["z"])
							if dx * dx + dz * dz < min_d * min_d:
								hit_rock = true
								break
						if hit_rock:
							break
					if hit_rock:
						break
				if hit_rock:
					bkt.remove_at(i)
				else:
					_record_tree(tx, tz, tr)
					kept += 1
	total_tree_count = kept

func _record_tree(x: float, z: float, r: float) -> void:
	var c := _chunk_idx(x, z)
	if c >= 0 and c < _tree_positions.size():
		(_tree_positions[c] as Array).append({"x": x, "z": z, "r": r})

func _overlaps_any_tree(x: float, z: float, buf_r: float) -> bool:
	var cx := clampi(int((x + _half_world) / _chunk_span), 0, SPATIAL_CHUNKS - 1)
	var cz := clampi(int((z + _half_world) / _chunk_span), 0, SPATIAL_CHUNKS - 1)
	for oz in range(maxi(0, cz - 1), mini(SPATIAL_CHUNKS - 1, cz + 1) + 1):
		for ox in range(maxi(0, cx - 1), mini(SPATIAL_CHUNKS - 1, cx + 1) + 1):
			var bucket: Array = _tree_positions[oz * SPATIAL_CHUNKS + ox]
			for t_var in bucket:
				var t: Dictionary = t_var
				var min_d := float(t["r"]) + buf_r
				var dx := x - float(t["x"])
				var dz := z - float(t["z"])
				if dx * dx + dz * dz < min_d * min_d:
					return true
	return false

func count_tree_boulder_overlaps() -> int:
	var overlaps := 0
	for c_idx in range(collider_chunks.size()):
		var bucket: Array = collider_chunks[c_idx]
		for c_var in bucket:
			var col: Dictionary = c_var
			if String(col["hit"]) != "rock" or String(col["kind"]) != "cyl":
				continue
			if not day0_peek and not (col["cleared"] as Dictionary).is_empty():
				continue
			if _overlaps_any_tree(float(col["x"]), float(col["z"]), float(col["r"])):
				overlaps += 1
	return overlaps

func _is_clear_zone(x: float, z: float) -> bool:
	if Vector2(x - 28.0, z - 108.0).length() < 15.0:
		return true
	if Vector2(x, z - 74.0).length() < 8.5:
		return true
	if Vector2(x + 54.0, z + 20.0).length() < 5.5:
		return true
	return false

func apply_quality_scale(lod_scale: float, grass_fade_scale: float, preset: String = "high") -> void:
	var lod0_s := lod_scale
	var lod1_s := lod_scale
	var detail_s := grass_fade_scale
	var hide_lod0 := false
	var hide_small_lod0 := false
	var lod0_min_end := 14.0
	var detail_min_end := 16.0
	var shadow_trunks := false
	var shadow_small_rocks := true
	if preset == "ultra":
		lod0_s = 1.20
		lod1_s = 1.20
		detail_s = 1.15
		hide_lod0 = false
		hide_small_lod0 = false
		shadow_trunks = true
		shadow_small_rocks = true
	elif preset == "laptop":
		lod0_s = 0.62
		lod1_s = 0.44
		detail_s = 0.65
		hide_lod0 = false
		hide_small_lod0 = true
		lod0_min_end = 68.0
		detail_min_end = 68.0
		shadow_trunks = false
		shadow_small_rocks = false
	elif preset == "low":
		lod0_s = 0.0
		lod1_s = 0.38
		detail_s = 0.55
		hide_lod0 = true
		hide_small_lod0 = true
		detail_min_end = 56.0
		shadow_trunks = false
		shadow_small_rocks = false
	else:
		lod0_s = 1.0
		lod1_s = 1.0
		detail_s = 1.0
		hide_lod0 = false
		hide_small_lod0 = false
		shadow_trunks = false
		shadow_small_rocks = true

	for rec_var in _lod_managed_nodes:
		var rec: Dictionary = rec_var
		var mmi := rec["node"] as MultiMeshInstance3D
		if mmi == null:
			continue
		var b_beg := float(rec["base_begin"])
		var b_end := float(rec["base_end"])
		var b_mar := float(rec.get("base_margin", 0.0))
		var role := String(rec["role"])
		var base_sh := bool(rec.get("base_shadow", false))
		if role == "lod0":
			if hide_lod0 or (hide_small_lod0 and b_end < 70.0):
				mmi.visible = false
			else:
				mmi.visible = true
				mmi.visibility_range_end = maxf(lod0_min_end, b_end * lod0_s)
				mmi.visibility_range_end_margin = maxf(2.0, b_mar * minf(1.0, lod0_s))
			mmi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON if base_sh else GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		elif role in ["tree_trunk_lod1", "tree_canopy_lod1", "rock_lod1", "landmark_lod1", "lod1"]:
			if hide_lod0 or b_beg <= 0.0 or (hide_small_lod0 and b_beg < 70.0):
				mmi.visibility_range_begin = 0.0
				mmi.visibility_range_begin_margin = 0.0
			else:
				mmi.visibility_range_begin = maxf(lod0_min_end, b_beg * lod0_s)
				mmi.visibility_range_begin_margin = maxf(2.0, b_mar * minf(1.0, lod0_s))
			mmi.visibility_range_end = maxf(68.0, b_end * lod1_s) if b_end > 0.0 else 0.0
			var allow_sh := base_sh and not (role == "tree_trunk_lod1" and not shadow_trunks) and not (role == "rock_lod1" and not shadow_small_rocks)
			mmi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON if allow_sh else GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		else:
			if b_end > 0.0:
				mmi.visibility_range_end = maxf(detail_min_end, b_end * detail_s)
			mmi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON if base_sh else GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	if grass_mat != null:
		grass_mat.set_shader_parameter("fade_start", 60.0 * detail_s)
		grass_mat.set_shader_parameter("fade_end", 98.0 * detail_s)
	if wildflower_mat != null:
		wildflower_mat.set_shader_parameter("fade_start", 58.0 * detail_s)
		wildflower_mat.set_shader_parameter("fade_end", 92.0 * detail_s)
	if reed_mat != null:
		reed_mat.set_shader_parameter("fade_start", 65.0 * detail_s)
		reed_mat.set_shader_parameter("fade_end", 105.0 * detail_s)

func _build_corridor_grid(polys: Array) -> void:
	var n := CORRIDOR_GRID_N * CORRIDOR_GRID_N
	_corridor_grid.resize(n)
	for i in range(n):
		_corridor_grid[i] = []
	for poly in polys:
		for pt in poly:
			var p: Vector2 = pt
			var cx := clampi(int((p.x + _half_world) / _corridor_cell_span), 0, CORRIDOR_GRID_N - 1)
			var cz := clampi(int((p.y + _half_world) / _corridor_cell_span), 0, CORRIDOR_GRID_N - 1)
			(_corridor_grid[cz * CORRIDOR_GRID_N + cx] as Array).append(p)
	_corridor_grid_ready = true

func _near_corridor(x: float, z: float, polys: Array, rad: float = 2.8) -> bool:
	var r2 := rad * rad
	if _corridor_grid_ready:
		var cx0 := clampi(int((x - rad + _half_world) / _corridor_cell_span), 0, CORRIDOR_GRID_N - 1)
		var cx1 := clampi(int((x + rad + _half_world) / _corridor_cell_span), 0, CORRIDOR_GRID_N - 1)
		var cz0 := clampi(int((z - rad + _half_world) / _corridor_cell_span), 0, CORRIDOR_GRID_N - 1)
		var cz1 := clampi(int((z + rad + _half_world) / _corridor_cell_span), 0, CORRIDOR_GRID_N - 1)
		for cz in range(cz0, cz1 + 1):
			for cx in range(cx0, cx1 + 1):
				var bucket: Array = _corridor_grid[cz * CORRIDOR_GRID_N + cx]
				for pt in bucket:
					var p: Vector2 = pt
					var dx := x - p.x
					var dz := z - p.y
					if dx * dx + dz * dz < r2:
						return true
		return false
	for poly in polys:
		for pt in poly:
			var p: Vector2 = pt
			var dx := x - p.x
			var dz := z - p.y
			if dx * dx + dz * dz < r2:
				return true
	return false

func _near_water(terrain: TerrainSystem, x: float, z: float, buf: float) -> bool:
	return terrain.is_water_at(x, z) or terrain.is_water_at(x + buf, z) or terrain.is_water_at(x - buf, z) or terrain.is_water_at(x, z + buf) or terrain.is_water_at(x, z - buf)

func clear_nature_in_radius(x: float, z: float, radius: float, reason_id: String) -> void:
	var r2 := radius * radius
	var search_r := radius + 14.0
	var cx0 := clampi(int((x - search_r + _half_world) / _chunk_span), 0, SPATIAL_CHUNKS - 1)
	var cx1 := clampi(int((x + search_r + _half_world) / _chunk_span), 0, SPATIAL_CHUNKS - 1)
	var cz0 := clampi(int((z - search_r + _half_world) / _chunk_span), 0, SPATIAL_CHUNKS - 1)
	var cz1 := clampi(int((z + search_r + _half_world) / _chunk_span), 0, SPATIAL_CHUNKS - 1)

	for cz in range(cz0, cz1 + 1):
		for cx in range(cx0, cx1 + 1):
			var c_idx := cz * SPATIAL_CHUNKS + cx
			var bucket: Array = chunk_buckets[c_idx]
			var rock_dirty := false
			for rec in bucket:
				var hit := false
				var col_var = rec.get("col_spec", null)
				if typeof(col_var) == TYPE_DICTIONARY:
					var col: Dictionary = col_var
					var kind := String(col.get("kind", ""))
					if kind == "obb":
						var ox := float(col.get("cx", rec["x"]))
						var oz := float(col.get("cz", rec["z"]))
						var rx := float(col.get("rx", 1.0))
						var rz := float(col.get("rz", 0.0))
						var fx := float(col.get("fx", 0.0))
						var fz := float(col.get("fz", 1.0))
						var hx := float(col.get("hx", 0.5))
						var hz := float(col.get("hz", 0.5))
						var ddx := x - ox
						var ddz := z - oz
						var lx := ddx * rx + ddz * rz
						var lz := ddx * fx + ddz * fz
						var clx := clampf(lx, -hx, hx)
						var clz := clampf(lz, -hz, hz)
						var ex := lx - clx
						var ez := lz - clz
						hit = (ex * ex + ez * ez <= r2)
					elif kind == "cyl":
						var dx := float(rec["x"]) - x
						var dz := float(rec["z"]) - z
						var rr := radius + float(col.get("r", 0.0))
						hit = (dx * dx + dz * dz <= rr * rr)
				if not hit:
					var dx := float(rec["x"]) - x
					var dz := float(rec["z"]) - z
					hit = (dx * dx + dz * dz <= r2)
				if hit:
					var clr: Dictionary = rec["cleared"]
					if not clr.has(reason_id) and bool(rec.get("is_rock", false)):
						rock_dirty = true
					clr[reason_id] = true
					if not day0_peek:
						for mm in rec["mms"]:
							(mm as MultiMesh).set_instance_transform(rec["idx"], HIDDEN_XF)
			if rock_dirty and not day0_peek:
				if _batch_editing:
					_batch_dirty_rock_chunks[c_idx] = true
				else:
					_rebuild_rock_chunk_collider(c_idx)

func restore_nature_for_reason(reason_id: String) -> void:
	for c_idx in range(chunk_buckets.size()):
		var bucket: Array = chunk_buckets[c_idx]
		var rock_dirty := false
		for rec in bucket:
			var clr: Dictionary = rec["cleared"]
			if clr.erase(reason_id) and clr.is_empty():
				if bool(rec.get("is_rock", false)):
					rock_dirty = true
				if not day0_peek:
					for mm in rec["mms"]:
						(mm as MultiMesh).set_instance_transform(rec["idx"], rec["base_xf"])
		if rock_dirty and not day0_peek:
			_rebuild_rock_chunk_collider(c_idx)

func clear_all_reasons() -> void:
	for c_idx in range(chunk_buckets.size()):
		var bucket: Array = chunk_buckets[c_idx]
		var dirty := false
		for rec in bucket:
			var clr: Dictionary = rec["cleared"]
			if not clr.is_empty():
				dirty = true
			clr.clear()
			for mm in rec["mms"]:
				(mm as MultiMesh).set_instance_transform(rec["idx"], rec["base_xf"])
		if dirty:
			_rebuild_rock_chunk_collider(c_idx)

func set_day0_peek(enabled: bool) -> void:
	day0_peek = enabled
	for c_idx in range(chunk_buckets.size()):
		var bucket: Array = chunk_buckets[c_idx]
		var has_cleared := false
		for rec in bucket:
			var clr: Dictionary = rec["cleared"]
			if not clr.is_empty():
				has_cleared = true
			var show := enabled or clr.is_empty()
			var xf: Transform3D = rec["base_xf"] if show else HIDDEN_XF
			for mm in rec["mms"]:
				(mm as MultiMesh).set_instance_transform(rec["idx"], xf)
		if has_cleared:
			_rebuild_rock_chunk_collider(c_idx)

func _rebuild_rock_chunk_collider(c: int) -> void:
	if c < 0 or c >= _rock_shapes.size() or _rock_shapes[c] == null:
		return
	var items: Array = _rock_mesh_chunks[c]
	if items.is_empty():
		_rock_shapes[c].shape = null
		return
	var all_faces := PackedVector3Array()
	for rec_var in items:
		var rec: Dictionary = rec_var
		if not day0_peek and not (rec["cleared"] as Dictionary).is_empty():
			continue
		var tmpl: PackedVector3Array = _rock_col_templates.get(String(rec["mesh_key"]), PackedVector3Array())
		if tmpl.is_empty():
			continue
		var xf: Transform3D = rec["xf"]
		var base_len := all_faces.size()
		all_faces.resize(base_len + tmpl.size())
		for i in range(tmpl.size()):
			all_faces[base_len + i] = xf * tmpl[i]
	if all_faces.is_empty():
		_rock_shapes[c].shape = null
		return
	var shape := ConcavePolygonShape3D.new()
	shape.backface_collision = true
	shape.set_faces(all_faces)
	_rock_shapes[c].shape = shape

# --- Procedural Curved & Asymmetric Botanical Meshes ---

func _emit_quad(st: SurfaceTool, a: Vector3, b: Vector3, c: Vector3, d: Vector3, ua: Vector2, ub: Vector2, uc: Vector2, ud: Vector2) -> void:
	var n := (b - a).cross(d - a).normalized()
	if n.length_squared() < 0.01:
		n = Vector3.UP
	st.set_color(Color.WHITE)
	st.set_normal(n)
	st.set_uv(ua)
	st.add_vertex(a)
	st.set_uv(ub)
	st.add_vertex(b)
	st.set_uv(uc)
	st.add_vertex(c)
	st.set_uv(ua)
	st.add_vertex(a)
	st.set_uv(uc)
	st.add_vertex(c)
	st.set_uv(ud)
	st.add_vertex(d)

func _append_cyl(st: SurfaceTool, a: Vector3, b: Vector3, r_bot: float, r_top: float, segs: int) -> void:
	var axis := b - a
	if axis.length() < 0.04:
		return
	var up := axis.normalized()
	var ref := Vector3.RIGHT if absf(up.x) < 0.9 else Vector3.FORWARD
	var t1 := up.cross(ref).normalized()
	var t2 := up.cross(t1).normalized()
	for i in range(segs):
		var u0 := float(i) / float(segs)
		var u1 := float(i + 1) / float(segs)
		var ang0 := u0 * TAU
		var ang1 := u1 * TAU
		var d0 := t1 * cos(ang0) + t2 * sin(ang0)
		var d1 := t1 * cos(ang1) + t2 * sin(ang1)
		_emit_quad(st, a + d0 * r_bot, a + d1 * r_bot, b + d1 * r_top, b + d0 * r_top,
			Vector2(u0, 1.0), Vector2(u1, 1.0), Vector2(u1, 0.0), Vector2(u0, 0.0))

func _add_bough_card(st: SurfaceTool, origin: Vector3, dir_xz: Vector3, length: float, half_w: float, lift: float, droop: float, roll_tilt: float = 0.0) -> void:
	var fwd := Vector3(dir_xz.x, 0.0, dir_xz.z).normalized()
	var right := Vector3(-fwd.z, 0.0, fwd.x)
	var up_tilt := Vector3(0.0, 1.0, 0.0) + right * roll_tilt
	var segs := 3
	var v_lift := 0.24 * half_w
	for s in range(segs):
		var t0 := float(s) / float(segs)
		var t1 := float(s + 1) / float(segs)
		var p0 := origin + fwd * (t0 * length) + Vector3(0.0, lift * t0 - droop * t0 * t0, 0.0)
		var p1 := origin + fwd * (t1 * length) + Vector3(0.0, lift * t1 - droop * t1 * t1, 0.0)
		var w0 := half_w * (1.0 - t0 * 0.22)
		var w1 := half_w * (1.0 - t1 * 0.22)

		var l0 := p0 - right * w0 + up_tilt * v_lift
		var l1 := p1 - right * w1 + up_tilt * v_lift
		_emit_quad(st, l0, p0, p1, l1, Vector2(0.0, 1.0 - t0), Vector2(0.5, 1.0 - t0), Vector2(0.5, 1.0 - t1), Vector2(0.0, 1.0 - t1))

		var r0 := p0 + right * w0 + up_tilt * v_lift
		var r1 := p1 + right * w1 + up_tilt * v_lift
		_emit_quad(st, p0, r0, r1, p1, Vector2(0.5, 1.0 - t0), Vector2(1.0, 1.0 - t0), Vector2(1.0, 1.0 - t1), Vector2(0.5, 1.0 - t1))

func _make_spruce_trunk_mesh(height: float, r_bot: float, r_top: float, lean: float, branch_count: int, seed_i: int) -> ArrayMesh:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var rng := RandomNumberGenerator.new()
	rng.seed = seed_i
	var segs := 7
	for i in range(segs):
		var t0 := float(i) / float(segs)
		var t1 := float(i + 1) / float(segs)
		var p0 := Vector3(sin(t0 * PI) * lean, t0 * height, cos(t0 * 2.0) * lean * 0.4)
		var p1 := Vector3(sin(t1 * PI) * lean, t1 * height, cos(t1 * 2.0) * lean * 0.4)
		_append_cyl(st, p0, p1, lerpf(r_bot, r_top, t0), lerpf(r_bot, r_top, t1), 11)
	# 4 flared buttress roots gripping the earth
	for r_i in range(4):
		var r_ang := float(r_i) * TAU / 4.0 + lean * 0.8 + rng.randf_range(-0.2, 0.2)
		var dir := Vector3(cos(r_ang), 0.0, sin(r_ang))
		_append_cyl(st, Vector3(0.0, 0.88, 0.0) + dir * (r_bot * 0.35), dir * (r_bot * 2.1) + Vector3(0.0, -0.35, 0.0), r_bot * 0.56, r_bot * 0.16, 7)
	# Tapered 3D wooden branches reaching into spruce whorls
	for b_i in range(branch_count):
		var frac := float(b_i) / float(maxi(1, branch_count - 1))
		var tb := lerpf(0.20, 0.84, frac)
		var bp := Vector3(sin(tb * PI) * lean, tb * height, cos(tb * 2.0) * lean * 0.4)
		var b_ang := float(b_i) * 2.399 + rng.randf_range(-0.22, 0.22)
		var b_len := lerpf(1.95, 0.58, frac)
		var tip := bp + Vector3(cos(b_ang) * b_len, lerpf(-0.34, 0.18, frac), sin(b_ang) * b_len)
		_append_cyl(st, bp, tip, lerpf(0.09, 0.035, frac), 0.014, 5)
	st.generate_normals()
	return st.commit()

func _make_spruce_canopy_variant(seed_i: int, height: float, whorls: int, min_y: float, max_rad: float, lean: float, wind_bias: float, lift_bias: float) -> ArrayMesh:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var rng := RandomNumberGenerator.new()
	rng.seed = seed_i
	var top_h := height + 0.55
	for w in range(whorls):
		var t := float(w) / float(whorls - 1)
		var y := lerpf(min_y, top_h, t)
		var trunk_off := Vector3(sin(t * PI) * lean, 0.0, cos(t * 2.0) * lean * 0.4)
		var count := 7 if w < int(whorls * 0.4) else (5 if w < int(whorls * 0.8) else 4)
		var b_len := lerpf(max_rad, 0.68, pow(t, 0.84))
		var b_w := lerpf(max_rad * 0.46, 0.48, t)
		var lift := lerpf(-0.28 + lift_bias * 0.35, 0.56 + lift_bias * 0.25, t)
		var droop := lerpf(1.25 - lift_bias * 0.35, 0.14, t)
		for i in range(count):
			var ang := float(i) * TAU / float(count) + float(w) * 0.82 + rng.randf_range(-0.26, 0.26)
			var dir := Vector3(cos(ang), 0.0, sin(ang))
			if wind_bias > 0.05 and dir.x < -0.25 and rng.randf() < wind_bias * 0.55:
				continue
			var asym := 1.0 + dir.x * wind_bias * 0.48
			var j_len := maxf(0.55, b_len * asym * rng.randf_range(0.82, 1.20))
			_add_bough_card(st, trunk_off + Vector3(dir.x * 0.14, y + rng.randf_range(-0.18, 0.18), dir.z * 0.14), dir, j_len, b_w, lift, droop, rng.randf_range(-0.62, 0.62))
	st.generate_normals()
	st.generate_tangents()
	return _apply_canopy_dome_normals(st.commit(), 0.36, 0.82)

func _make_larch_trunk_mesh(height: float, seed_i: int) -> ArrayMesh:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var rng := RandomNumberGenerator.new()
	rng.seed = seed_i
	var segs := 6
	for i in range(segs):
		var t0 := float(i) / float(segs)
		var t1 := float(i + 1) / float(segs)
		var p0 := Vector3(sin(t0 * 2.6) * 0.26, t0 * height, cos(t0 * 2.2) * 0.18)
		var p1 := Vector3(sin(t1 * 2.6) * 0.26, t1 * height, cos(t1 * 2.2) * 0.18)
		_append_cyl(st, p0, p1, lerpf(0.36, 0.05, t0), lerpf(0.36, 0.05, t1), 10)
	for r_i in range(4):
		var r_ang := float(r_i) * TAU / 4.0 + 0.4
		var rdir := Vector3(cos(r_ang), 0.0, sin(r_ang))
		_append_cyl(st, Vector3(0.0, 0.78, 0.0) + rdir * 0.14, rdir * 0.85 + Vector3(0.0, -0.32, 0.0), 0.18, 0.05, 6)
	for b_i in range(10):
		var frac := float(b_i) / 9.0
		var tb := lerpf(0.28, 0.90, frac)
		var bp := Vector3(sin(tb * 2.6) * 0.26, tb * height, cos(tb * 2.2) * 0.18)
		var b_ang := float(b_i) * 2.399 + rng.randf_range(-0.3, 0.3)
		var b_len := lerpf(2.2, 0.75, frac)
		var tip := bp + Vector3(cos(b_ang) * b_len, lerpf(-0.18, 0.48, frac), sin(b_ang) * b_len)
		_append_cyl(st, bp, tip, lerpf(0.085, 0.03, frac), 0.012, 5)
	st.generate_normals()
	return st.commit()

func _make_larch_canopy_mesh(seed_i: int, height: float) -> ArrayMesh:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var rng := RandomNumberGenerator.new()
	rng.seed = seed_i
	for w in range(9):
		var t := float(w) / 8.0
		var y := lerpf(2.2, height + 0.4, t)
		var trunk_off := Vector3(sin(t * 2.6) * 0.26, 0.0, cos(t * 2.2) * 0.18)
		var count := 5 if w < 5 else 4
		var b_len := lerpf(2.55, 0.72, pow(t, 0.78))
		for i in range(count):
			var ang := float(i) * TAU / float(count) + float(w) * 1.05 + rng.randf_range(-0.32, 0.32)
			var dir := Vector3(cos(ang), 0.0, sin(ang))
			_add_bough_card(st, trunk_off + Vector3(dir.x * 0.18, y + rng.randf_range(-0.22, 0.22), dir.z * 0.18), dir, b_len * rng.randf_range(0.8, 1.25), lerpf(0.95, 0.46, t), lerpf(0.18, 0.55, t), 0.38, rng.randf_range(-0.42, 0.42))
	st.generate_normals()
	st.generate_tangents()
	return _apply_canopy_dome_normals(st.commit(), 0.38, 0.80)

func _make_pine_variant_trunk(height: float, lean: float, style: int, seed_i: int) -> ArrayMesh:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var rng := RandomNumberGenerator.new()
	rng.seed = seed_i
	var fork_y := height * 0.36
	var fork_p := Vector3(lean * 0.38, fork_y, lean * 0.15)
	_append_cyl(st, Vector3.ZERO, fork_p, 0.44, 0.30, 11)
	for r_i in range(4):
		var r_ang := float(r_i) * TAU / 4.0 + 0.35
		var rdir := Vector3(cos(r_ang), 0.0, sin(r_ang))
		_append_cyl(st, Vector3(0.0, 0.90, 0.0) + rdir * 0.15, rdir * 0.92 + Vector3(0.0, -0.35, 0.0), 0.22, 0.06, 7)
	if style == 2:
		# Twin-leader mountain pine
		var top_a := Vector3(lean + 1.15, height * 0.86, 0.45)
		var top_b := Vector3(-lean * 0.55 - 0.95, height * 0.74, -0.55)
		_append_cyl(st, fork_p, top_a, 0.22, 0.11, 8)
		_append_cyl(st, fork_p, top_b, 0.19, 0.09, 8)
		for top_pt in [top_a, top_b]:
			for li in range(3):
				var la := float(li) * TAU / 3.0 + rng.randf_range(-0.25, 0.25)
				var lb: Vector3 = top_pt + Vector3(cos(la) * 1.45, rng.randf_range(0.65, 1.15), sin(la) * 1.45)
				_append_cyl(st, top_pt, lb, 0.11, 0.04, 6)
	else:
		var mid_p := Vector3(lean * (1.05 if style == 1 else 0.75), height * 0.68, -lean * 0.25)
		_append_cyl(st, fork_p, mid_p, 0.30, 0.19, 9)
		var limbs := [
			mid_p + Vector3(1.85, 1.45, 0.85),
			mid_p + Vector3(-1.65, 1.15, -1.05),
			mid_p + Vector3(0.45, 1.90, -1.60),
			mid_p + Vector3(-0.65, 1.55, 1.70)
		]
		for lb_var in limbs:
			var lb: Vector3 = lb_var
			_append_cyl(st, mid_p, lb, 0.14, 0.055, 7)
			var sub_a := lb + Vector3((lb.x - mid_p.x) * 0.38, 0.52, (lb.z - mid_p.z) * 0.38)
			_append_cyl(st, mid_p.lerp(lb, 0.65), sub_a, 0.065, 0.022, 5)
	st.generate_normals()
	return st.commit()

func _make_pine_variant_canopy(height: float, lean: float, style: int, seed_i: int) -> ArrayMesh:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var rng := RandomNumberGenerator.new()
	rng.seed = seed_i
	var hubs: Array[Vector3] = []
	if style == 2:
		var top_a := Vector3(lean + 1.15, height * 0.86, 0.45)
		var top_b := Vector3(-lean * 0.55 - 0.95, height * 0.74, -0.55)
		hubs = [
			top_a + Vector3(1.1, 0.85, 0.5),
			top_a + Vector3(-0.6, 0.75, 0.9),
			top_a + Vector3(0.0, 1.35, -0.4),
			top_b + Vector3(-1.0, 0.80, -0.4),
			top_b + Vector3(0.4, 0.95, 0.6)
		]
	else:
		var mid_p := Vector3(lean * (1.05 if style == 1 else 0.75), height * 0.68, -lean * 0.25)
		hubs = [
			mid_p + Vector3(1.85, 1.55, 0.85),
			mid_p + Vector3(-1.65, 1.25, -1.05),
			mid_p + Vector3(0.45, 2.00, -1.60),
			mid_p + Vector3(-0.65, 1.65, 1.70),
			mid_p + Vector3(0.0, 2.45, 0.0)
		]
	for hub in hubs:
		for i in range(6):
			var ang := float(i) * TAU / 6.0 + rng.randf_range(-0.35, 0.35)
			var dir := Vector3(cos(ang), 0.0, sin(ang))
			_add_bough_card(st, hub, dir, rng.randf_range(1.35, 2.05), rng.randf_range(0.82, 1.18), rng.randf_range(0.22, 0.62), 0.18, rng.randf_range(-0.32, 0.32))
	st.generate_normals()
	st.generate_tangents()
	return _apply_canopy_dome_normals(st.commit(), 0.52, 0.82)

func _make_birch_variant_trunk(style: int, seed_i: int) -> ArrayMesh:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var rng := RandomNumberGenerator.new()
	rng.seed = seed_i
	if style == 0:
		# Graceful slender single curved silver birch
		_append_cyl(st, Vector3.ZERO, Vector3(0.22, 2.6, 0.12), 0.24, 0.15, 10)
		_append_cyl(st, Vector3(0.22, 2.6, 0.12), Vector3(-0.08, 5.2, -0.14), 0.15, 0.07, 9)
		for r_i in range(4):
			var ra := float(r_i) * TAU / 4.0
			var rd := Vector3(cos(ra), 0.0, sin(ra))
			_append_cyl(st, Vector3(0.0, 0.60, 0.0), rd * 0.52 + Vector3(0.0, -0.28, 0.0), 0.13, 0.04, 6)
		for i in range(4):
			var ang := float(i) * TAU / 4.0 + 0.3
			var tip := Vector3(cos(ang) * 1.45, 5.7 + rng.randf_range(-0.3, 0.3), sin(ang) * 1.45)
			_append_cyl(st, Vector3(0.10, 3.3, 0.04), tip, 0.075, 0.025, 6)
	elif style == 1:
		# V-forked double-stem birch
		_append_cyl(st, Vector3.ZERO, Vector3(0.06, 1.45, 0.0), 0.27, 0.19, 10)
		for side_i in range(2):
			var s_sign := -1.0 if side_i == 0 else 1.0
			var mid := Vector3(s_sign * 0.65, 3.2, s_sign * 0.22)
			var top := Vector3(s_sign * 1.15, 5.6 + float(side_i) * 0.4, -s_sign * 0.15)
			_append_cyl(st, Vector3(0.06, 1.45, 0.0), mid, 0.15, 0.09, 8)
			_append_cyl(st, mid, top, 0.09, 0.035, 6)
			_append_cyl(st, mid.lerp(top, 0.45), top + Vector3(s_sign * 0.55, 0.45, 0.45), 0.045, 0.015, 5)
	else:
		# 3-stem arching birch clump
		var offsets := [Vector3(0.75, 5.5, 0.28), Vector3(-0.72, 4.9, 0.42), Vector3(0.08, 5.2, -0.78)]
		for off in offsets:
			var mid := Vector3(off.x * 0.48, 2.5, off.z * 0.48)
			_append_cyl(st, Vector3.ZERO, mid, 0.18, 0.11, 9)
			_append_cyl(st, mid, off, 0.11, 0.04, 7)
			_append_cyl(st, mid.lerp(off, 0.5), off + Vector3(off.z * 0.35, 0.45, -off.x * 0.35), 0.05, 0.015, 5)
	st.generate_normals()
	return st.commit()

func _make_birch_variant_canopy(style: int, seed_i: int) -> ArrayMesh:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var rng := RandomNumberGenerator.new()
	rng.seed = seed_i
	var hubs: Array[Vector3]
	if style == 0:
		hubs = [Vector3(-0.08, 5.6, -0.14), Vector3(1.15, 5.2, 0.5), Vector3(-1.1, 4.9, -0.4), Vector3(0.3, 4.8, 1.1)]
	elif style == 1:
		hubs = [Vector3(-1.15, 5.5, 0.15), Vector3(1.15, 5.9, -0.15), Vector3(-0.5, 4.6, 0.8), Vector3(0.6, 4.9, -0.8)]
	else:
		hubs = [Vector3(0.85, 5.4, 0.35), Vector3(-0.82, 4.8, 0.50), Vector3(0.10, 5.1, -0.85), Vector3(0.0, 5.8, 0.0)]
	for hub in hubs:
		for i in range(7):
			var ang := float(i) * TAU / 7.0 + rng.randf_range(-0.35, 0.35)
			var dir := Vector3(cos(ang), 0.0, sin(ang))
			_add_bough_card(st, hub + Vector3(0.0, rng.randf_range(-0.35, 0.35), 0.0), dir, rng.randf_range(1.15, 1.85), rng.randf_range(0.66, 0.96), rng.randf_range(0.2, 0.78), 0.22, rng.randf_range(-0.35, 0.35))
	st.generate_normals()
	st.generate_tangents()
	return _apply_canopy_dome_normals(st.commit(), 0.56, 0.82)

func _make_ash_variant_trunk(style: int, seed_i: int) -> ArrayMesh:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var rng := RandomNumberGenerator.new()
	rng.seed = seed_i
	var fork_h := 2.9 if style == 0 else (2.1 if style == 1 else 2.6)
	var lean_x := 0.55 if style == 2 else 0.12
	_append_cyl(st, Vector3.ZERO, Vector3(lean_x, fork_h, -0.10), 0.38, 0.23, 12)
	for r_i in range(4):
		var ra := float(r_i) * TAU / 4.0 + 0.25
		var rd := Vector3(cos(ra), 0.0, sin(ra))
		_append_cyl(st, Vector3(0.0, 0.85, 0.0), rd * 0.82 + Vector3(0.0, -0.35, 0.0), 0.21, 0.055, 7)
	var limbs_n := 5 if style == 1 else 4
	var spread_r := 2.25 if style == 1 else 1.75
	var top_y := 6.0 if style == 0 else 5.1
	for i in range(limbs_n):
		var ang := float(i) * TAU / float(limbs_n) + 0.45
		var bias_x := 0.75 if style == 2 else 0.0
		var fork_tip := Vector3(lean_x + bias_x + cos(ang) * spread_r, top_y + rng.randf_range(-0.35, 0.45), sin(ang) * spread_r)
		var base_p := Vector3(lean_x, fork_h, -0.10)
		_append_cyl(st, base_p, fork_tip, 0.14, 0.05, 7)
		_append_cyl(st, base_p.lerp(fork_tip, 0.58), fork_tip + Vector3(-sin(ang) * 0.65, 0.62, cos(ang) * 0.65), 0.06, 0.02, 5)
	st.generate_normals()
	return st.commit()

func _make_ash_variant_canopy(style: int, seed_i: int) -> ArrayMesh:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var rng := RandomNumberGenerator.new()
	rng.seed = seed_i
	var r_spread := 1.85 if style == 1 else 1.35
	var base_y := 5.7 if style == 0 else (4.8 if style == 1 else 5.2)
	var off_x := 0.85 if style == 2 else 0.0
	var hubs := [
		Vector3(off_x, base_y + 0.85, 0.0),
		Vector3(off_x + r_spread, base_y, 0.45),
		Vector3(off_x - r_spread * (0.6 if style == 2 else 1.0), base_y - 0.15, -0.45),
		Vector3(off_x + 0.4, base_y - 0.1, -r_spread),
		Vector3(off_x - 0.4, base_y + 0.1, r_spread)
	]
	for hub in hubs:
		for i in range(8):
			var ang := float(i) * TAU / 8.0 + rng.randf_range(-0.32, 0.32)
			var dir := Vector3(cos(ang), 0.0, sin(ang))
			_add_bough_card(st, hub + Vector3(0.0, rng.randf_range(-0.4, 0.4), 0.0), dir, rng.randf_range(1.25, 2.05), rng.randf_range(0.74, 1.08), rng.randf_range(0.15, 0.85), 0.24, rng.randf_range(-0.35, 0.35))
	st.generate_normals()
	st.generate_tangents()
	return _apply_canopy_dome_normals(st.commit(), 0.56, 0.82)

func _make_krummholz_variant_trunk(style: int) -> ArrayMesh:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	if style == 0:
		_append_cyl(st, Vector3.ZERO, Vector3(0.65, 0.85, 0.25), 0.22, 0.12, 7)
		_append_cyl(st, Vector3(0.65, 0.85, 0.25), Vector3(1.35, 1.65, -0.25), 0.12, 0.055, 6)
		_append_cyl(st, Vector3(0.65, 0.85, 0.25), Vector3(-0.35, 1.50, 0.72), 0.10, 0.045, 6)
	else:
		_append_cyl(st, Vector3.ZERO, Vector3(0.45, 1.4, 0.10), 0.23, 0.13, 7)
		_append_cyl(st, Vector3(0.45, 1.4, 0.10), Vector3(1.55, 2.65, -0.20), 0.13, 0.05, 6)
		_append_cyl(st, Vector3(0.45, 1.4, 0.10), Vector3(-0.45, 2.15, 0.25), 0.07, 0.02, 5)
	st.generate_normals()
	return st.commit()

func _make_krummholz_variant_canopy(style: int, seed_i: int) -> ArrayMesh:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var rng := RandomNumberGenerator.new()
	rng.seed = seed_i
	var hubs := [Vector3(1.35, 1.70, -0.25), Vector3(-0.35, 1.55, 0.72)] if style == 0 else [Vector3(1.55, 2.70, -0.20), Vector3(0.95, 2.25, 0.15)]
	for h in hubs:
		for i in range(6):
			var ang := float(i) * TAU / 6.0 + rng.randf_range(-0.25, 0.25)
			_add_bough_card(st, h, Vector3(cos(ang), 0.0, sin(ang)), rng.randf_range(1.05, 1.45), 0.74, 0.24, 0.18, rng.randf_range(-0.25, 0.25))
	st.generate_normals()
	st.generate_tangents()
	return _apply_canopy_dome_normals(st.commit(), 0.44, 0.80)

func _make_snag_variant_mesh(style: int) -> ArrayMesh:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	if style == 0:
		_append_cyl(st, Vector3.ZERO, Vector3(0.25, 4.4, -0.12), 0.34, 0.17, 8)
		_append_cyl(st, Vector3(0.25, 4.4, -0.12), Vector3(0.48, 7.6, 0.16), 0.17, 0.045, 7)
		_append_cyl(st, Vector3(0.22, 3.4, -0.05), Vector3(1.45, 4.5, 0.52), 0.09, 0.02, 5)
		_append_cyl(st, Vector3(0.32, 5.1, 0.02), Vector3(-1.15, 6.1, -0.62), 0.08, 0.02, 5)
	else:
		_append_cyl(st, Vector3.ZERO, Vector3(0.10, 2.4, 0.08), 0.36, 0.22, 8)
		_append_cyl(st, Vector3(0.10, 2.4, 0.08), Vector3(1.25, 5.9, -0.35), 0.15, 0.04, 7)
		_append_cyl(st, Vector3(0.10, 2.4, 0.08), Vector3(-1.05, 5.1, 0.55), 0.14, 0.035, 7)
		_append_cyl(st, Vector3(0.82, 4.5, -0.18), Vector3(1.95, 5.2, 0.35), 0.07, 0.018, 5)
	st.generate_normals()
	return st.commit()

func _make_shrub_variant_mesh(style: int) -> ArrayMesh:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var count := 8 if style == 0 else 10
	var rad := 1.05 if style == 0 else 1.38
	for i in range(count):
		var ang := float(i) * TAU / float(count) + (0.25 if i % 2 == 0 else 0.0)
		_add_bough_card(st, Vector3(0.0, 0.10 if style == 0 else 0.14, 0.0), Vector3(cos(ang), 0.0, sin(ang)), rad, 0.58 if style == 0 else 0.66, 0.68 if i % 2 == 0 else 0.92, 0.25, 0.28 if i % 2 == 0 else -0.28)
	st.generate_normals()
	st.generate_tangents()
	return _apply_canopy_dome_normals(st.commit(), 0.45, 0.78)

func _make_fern_rosette_mesh() -> ArrayMesh:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	for i in range(8):
		var ang := float(i) * TAU / 8.0 + (0.2 if i % 2 == 0 else 0.0)
		var dir := Vector3(cos(ang), 0.0, sin(ang))
		var len_f := 1.05 if i % 2 == 0 else 0.82
		var lift := 0.58 if i % 2 == 0 else 0.72
		_add_bough_card(st, Vector3(0.0, 0.03, 0.0), dir, len_f, 0.28, lift, 0.42)
	st.generate_normals()
	st.generate_tangents()
	return st.commit()

func _make_grass_clump_mesh() -> ArrayMesh:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	for i in range(4):
		var ang := float(i) * PI / 4.0
		var tang := Vector3(cos(ang), 0.0, sin(ang))
		var norm := Vector3(-tang.z, 0.0, tang.x)
		var dir_sign := 1.0 if (i % 2 == 0) else -1.0
		var h := 0.40 if (i % 2 == 0) else 0.34
		var hw0 := 0.56
		var hw1 := 0.50
		for s in range(2):
			var t0 := float(s) / 2.0
			var t1 := float(s + 1) / 2.0
			var bend0 := norm * (dir_sign * 0.13 * t0 * t0)
			var bend1 := norm * (dir_sign * 0.13 * t1 * t1)
			var c0 := bend0 + Vector3(0.0, h * t0, 0.0)
			var c1 := bend1 + Vector3(0.0, h * t1, 0.0)
			var w0 := lerpf(hw0, hw1, t0)
			var w1 := lerpf(hw0, hw1, t1)
			_emit_quad(
				st,
				c0 - tang * w0, c0 + tang * w0,
				c1 + tang * w1, c1 - tang * w1,
				Vector2(0.0, 1.0 - t0), Vector2(1.0, 1.0 - t0),
				Vector2(1.0, 1.0 - t1), Vector2(0.0, 1.0 - t1)
			)
	st.generate_normals()
	st.generate_tangents()
	return st.commit()

func _make_wildflower_mesh() -> ArrayMesh:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var stem_c := Color(0.28, 0.48, 0.22)
	var petal_c := Color(1.0, 1.0, 1.0)
	for f in range(3):
		var ang := float(f) * TAU / 3.0 + 0.3
		var off := Vector3(cos(ang) * 0.12, 0.0, sin(ang) * 0.12)
		var h := 0.34 + float(f % 2) * 0.10
		var s := Vector3(-sin(ang), 0.0, cos(ang)) * 0.015
		var top := off + Vector3(cos(ang) * 0.04, h, sin(ang) * 0.04)
		_emit_colored_quad(st, off - s, off + s, top + s, top - s, stem_c, stem_c, stem_c, stem_c, Vector2(0.0, 1.0), Vector2(1.0, 1.0), Vector2(1.0, 0.3), Vector2(0.0, 0.3))
		for p in range(5):
			var pang := float(p) * TAU / 5.0
			var pd := Vector3(cos(pang), 0.0, sin(pang))
			var ps := Vector3(-pd.z, 0.0, pd.x) * 0.028
			var p_in := top + Vector3(0.0, 0.01, 0.0)
			var p_out := top + pd * 0.068 + Vector3(0.0, 0.025, 0.0)
			_emit_colored_quad(st, p_in - ps * 0.4, p_in + ps * 0.4, p_out + ps, p_out - ps, petal_c, petal_c, petal_c, petal_c, Vector2(0.0, 0.2), Vector2(1.0, 0.2), Vector2(1.0, 0.0), Vector2(0.0, 0.0))
	st.generate_normals()
	st.generate_tangents()
	return st.commit()

func _make_scree_pebble_mesh() -> ArrayMesh:
	var data := _build_cleaved_sphere_data(11.3, 8, 5, 7)
	return _commit_sculpted_rock_mesh(data["verts"], data["indices"])

func _make_reed_clump_mesh() -> ArrayMesh:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	for i in range(3):
		var ang := float(i) * PI / 3.0
		var dx := cos(ang) * 0.52
		var dz := sin(ang) * 0.52
		var h := 1.45
		_emit_quad(
			st,
			Vector3(-dx, 0.0, -dz),
			Vector3(dx, 0.0, dz),
			Vector3(dx * 1.06, h, dz * 1.06),
			Vector3(-dx * 1.06, h, -dz * 1.06),
			Vector2(0.0, 1.0), Vector2(1.0, 1.0), Vector2(1.0, 0.0), Vector2(0.0, 0.0)
		)
	st.generate_normals()
	st.generate_tangents()
	return st.commit()

func _commit_sculpted_rock_mesh(verts: PackedVector3Array, indices: PackedInt32Array) -> ArrayMesh:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	st.set_smooth_group(0)
	if indices.is_empty():
		for i in range(0, verts.size(), 3):
			for k in range(3):
				var v := verts[i + k]
				var ao := clampf(0.68 + v.length() * 0.26 + sin(v.y * 5.2 + v.x * 3.1) * 0.08, 0.56, 1.05)
				st.set_color(Color(ao, ao, ao, 1.0))
				st.set_uv(Vector2(0.5, 0.5))
				st.add_vertex(v)
		st.index()
	else:
		for vi in range(verts.size()):
			var v := verts[vi]
			var ao := clampf(0.68 + v.length() * 0.26 + sin(v.y * 5.2 + v.x * 3.1) * 0.08, 0.56, 1.05)
			st.set_color(Color(ao, ao, ao, 1.0))
			st.set_uv(Vector2(0.5, 0.5))
			st.add_vertex(v)
		for ii in indices:
			st.add_index(ii)
	st.generate_normals()
	return st.commit()

func _displace_rock_vertex(v: Vector3, seed_off: float, planes: Array, strata_freq: float, fissure_amp: float) -> Vector3:
	var out := v
	for p_item in planes:
		var pn: Vector3 = p_item["n"]
		var pd: float = float(p_item["d"])
		var dot_v := out.dot(pn)
		if dot_v > pd:
			out -= pn * ((dot_v - pd) * 0.88)
	var fissure := (1.0 - absf(sin(out.x * 4.4 + out.z * 2.1 + seed_off))) * fissure_amp
	var ledge := sin(out.y * strata_freq + out.x * 1.6 + seed_off) * (fissure_amp * 0.65)
	var micro := (TerrainMath.value_noise(out.x * 2.8 + seed_off, out.y * 2.4 + out.z * 2.8) - 0.5) * 0.14
	out += Vector3(ledge + micro, micro * 0.6, -fissure + micro)
	return out

func _build_cleaved_sphere_data(seed_off: float, r_segs: int, rings_n: int, plane_count: int) -> Dictionary:
	var sph := SphereMesh.new()
	sph.radius = 1.0
	sph.height = 2.0
	sph.radial_segments = r_segs
	sph.rings = rings_n
	var arr := sph.get_mesh_arrays()
	var verts: PackedVector3Array = arr[Mesh.ARRAY_VERTEX]
	var rng := RandomNumberGenerator.new()
	rng.seed = int(seed_off * 1000.0)
	var planes := []
	for _k in range(plane_count):
		var n := Vector3(rng.randf_range(-1.0, 1.0), rng.randf_range(-0.85, 1.0), rng.randf_range(-1.0, 1.0)).normalized()
		planes.append({"n": n, "d": rng.randf_range(0.55, 0.85)})
	for i in range(verts.size()):
		var v := _displace_rock_vertex(verts[i], seed_off, planes, 3.8, 0.12)
		if v.y < -0.35:
			v.y *= 0.66
		verts[i] = v
	return {"verts": verts, "indices": arr[Mesh.ARRAY_INDEX]}

func _make_highpoly_boulder_mesh(seed_off: float, r_segs: int = 18, rings_n: int = 12) -> ArrayMesh:
	var data := _build_cleaved_sphere_data(seed_off, r_segs, rings_n, 14)
	return _commit_sculpted_rock_mesh(data["verts"], data["indices"])

func _make_highpoly_boulder_cluster_mesh(seed_off: float, r_segs: int = 12, rings_n: int = 8) -> ArrayMesh:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	st.set_smooth_group(0)
	var configs := [
		{"off": Vector3.ZERO, "scale": Vector3(1.0, 0.88, 1.0), "yaw": 0.2, "seed": seed_off},
		{"off": Vector3(-0.72, -0.22, 0.44), "scale": Vector3(0.64, 0.58, 0.68), "yaw": 1.4, "seed": seed_off + 2.3},
		{"off": Vector3(0.68, -0.26, -0.34), "scale": Vector3(0.56, 0.50, 0.60), "yaw": -0.9, "seed": seed_off + 5.1}
	]
	for cfg in configs:
		var d := _build_cleaved_sphere_data(float(cfg["seed"]), r_segs, rings_n, 10)
		var verts: PackedVector3Array = d["verts"]
		var indices: PackedInt32Array = d["indices"]
		var xf := Transform3D(Basis().rotated(Vector3.UP, float(cfg["yaw"])).scaled(cfg["scale"]), cfg["off"])
		if indices.is_empty():
			for i in range(0, verts.size(), 3):
				for k in range(3):
					var lv := verts[i + k]
					var ao := clampf(0.66 + lv.length() * 0.26, 0.54, 1.05)
					st.set_color(Color(ao, ao, ao, 1.0))
					st.set_uv(Vector2(0.5, 0.5))
					st.add_vertex(xf * lv)
		else:
			for i in range(0, indices.size(), 3):
				for k in range(3):
					var lv := verts[indices[i + k]]
					var ao := clampf(0.66 + lv.length() * 0.26, 0.54, 1.05)
					st.set_color(Color(ao, ao, ao, 1.0))
					st.set_uv(Vector2(0.5, 0.5))
					st.add_vertex(xf * lv)
	st.index()
	st.generate_normals()
	return st.commit()

func _make_highpoly_cliff_wall_mesh(seed_off: float, sub_w: int = 16, sub_h: int = 18, sub_d: int = 8) -> ArrayMesh:
	var bm := BoxMesh.new()
	bm.size = Vector3(1.8, 2.2, 1.1)
	bm.subdivide_width = sub_w
	bm.subdivide_height = sub_h
	bm.subdivide_depth = sub_d
	var arr := bm.get_mesh_arrays()
	var verts: PackedVector3Array = arr[Mesh.ARRAY_VERTEX]
	var planes := [
		{"n": Vector3(0.84, 0.42, 0.34).normalized(), "d": 0.72},
		{"n": Vector3(-0.82, 0.45, 0.35).normalized(), "d": 0.70},
		{"n": Vector3(0.10, 0.88, 0.46).normalized(), "d": 0.85},
		{"n": Vector3(0.28, -0.35, 0.89).normalized(), "d": 0.64}
	]
	for i in range(verts.size()):
		var v := verts[i]
		var edge_taper := clampf(1.0 - pow(absf(v.x) / 0.92, 2.2), 0.15, 1.0) * clampf(1.0 - pow(absf(v.y) / 1.12, 2.4), 0.2, 1.0)
		var front := clampf((v.z + 0.25) / 0.80, 0.0, 1.0) * edge_taper
		var chimney := (1.0 - absf(sin(v.x * 5.2 + seed_off))) * 0.28 - 0.08
		var strata := sin(v.y * 6.4 + v.x * 1.5) * 0.16
		var overhang := smoothstep(-0.3, 0.85, v.y) * 0.22 * front
		v.z = v.z * edge_taper + (chimney + overhang + strata * 0.55) * front
		v.x += sin(v.y * 3.8 + seed_off) * 0.10
		v = _displace_rock_vertex(v, seed_off, planes, 5.4, 0.15 * front)
		verts[i] = v
	return _commit_sculpted_rock_mesh(verts, arr[Mesh.ARRAY_INDEX])


func _make_highpoly_rock_ledge_mesh(seed_off: float, sub_w: int = 16, sub_h: int = 8, sub_d: int = 12) -> ArrayMesh:
	var bm := BoxMesh.new()
	bm.size = Vector3(2.2, 1.0, 1.8)
	bm.subdivide_width = sub_w
	bm.subdivide_height = sub_h
	bm.subdivide_depth = sub_d
	var arr := bm.get_mesh_arrays()
	var verts: PackedVector3Array = arr[Mesh.ARRAY_VERTEX]
	var planes := [
		{"n": Vector3(0.75, 0.55, 0.36).normalized(), "d": 0.82},
		{"n": Vector3(-0.78, 0.52, 0.34).normalized(), "d": 0.80},
		{"n": Vector3(0.05, 0.15, 0.98).normalized(), "d": 0.82}
	]
	for i in range(verts.size()):
		var v := verts[i]
		var top := smoothstep(0.0, 0.45, v.y)
		var lip := (1.0 - absf(sin(v.x * 3.6 + seed_off))) * 0.22 * smoothstep(-0.2, 0.9, v.z)
		v.z += lip
		v.y += (TerrainMath.fbm(v.x * 1.8 + seed_off, v.z * 1.8, 2) - 0.5) * 0.24 * top
		v = _displace_rock_vertex(v, seed_off, planes, 4.5, 0.10)
		verts[i] = v
	return _commit_sculpted_rock_mesh(verts, arr[Mesh.ARRAY_INDEX])


func _make_highpoly_crag_spire_mesh(seed_off: float, r_segs: int = 24, rings_n: int = 18) -> ArrayMesh:
	var sph := SphereMesh.new()
	sph.radius = 1.0
	sph.height = 2.0
	sph.radial_segments = r_segs
	sph.rings = rings_n
	var arr := sph.get_mesh_arrays()
	var verts: PackedVector3Array = arr[Mesh.ARRAY_VERTEX]
	var rng := RandomNumberGenerator.new()
	rng.seed = int(seed_off * 1000.0) + 41
	var planes := [
		{"n": Vector3(0.78, 0.58, 0.22).normalized(), "d": 0.58},
		{"n": Vector3(-0.76, 0.62, -0.18).normalized(), "d": 0.56},
		{"n": Vector3(0.14, 0.64, 0.75).normalized(), "d": 0.58},
		{"n": Vector3(-0.18, 0.60, -0.78).normalized(), "d": 0.56}
	]
	for _k in range(8):
		var n := Vector3(rng.randf_range(-1.0, 1.0), rng.randf_range(0.05, 0.92), rng.randf_range(-1.0, 1.0)).normalized()
		planes.append({"n": n, "d": rng.randf_range(0.54, 0.80)})
	for i in range(verts.size()):
		var v := verts[i]
		var h_t := clampf((v.y + 1.0) * 0.5, 0.0, 1.0)
		var taper := clampf(1.08 - h_t * 0.78, 0.20, 1.15)
		var ang := atan2(v.z, v.x)
		var flute := 0.82 + pow(absf(cos(ang * 2.0 + seed_off)), 0.7) * 0.34
		# Asymmetric shoulder spur on side
		var shoulder := exp(-pow((v.x - 0.35) / 0.3, 2.0) - pow((v.y + 0.1) / 0.45, 2.0)) * 0.35
		v.x = v.x * taper * flute + shoulder
		v.z *= taper * flute * 0.88
		v.y = v.y * 1.55 + 0.28
		v = _displace_rock_vertex(v, seed_off, planes, 5.2, 0.11)
		verts[i] = v
	return _commit_sculpted_rock_mesh(verts, arr[Mesh.ARRAY_INDEX])


func _make_fallen_log_mesh() -> ArrayMesh:
	var cyl := CylinderMesh.new()
	cyl.top_radius = 0.22
	cyl.bottom_radius = 0.30
	cyl.height = 4.6
	cyl.radial_segments = 10
	var arr := cyl.get_mesh_arrays()
	var verts: PackedVector3Array = arr[Mesh.ARRAY_VERTEX]
	for i in range(verts.size()):
		var v := verts[i]
		verts[i] = Vector3(v.x, v.z, v.y)
	arr[Mesh.ARRAY_VERTEX] = verts
	var m := ArrayMesh.new()
	m.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arr)
	var st := SurfaceTool.new()
	st.create_from(m, 0)
	st.generate_normals()
	return st.commit()

func _emit_colored_quad(st: SurfaceTool, a: Vector3, b: Vector3, c: Vector3, d: Vector3, ca: Color, cb: Color, cc: Color, cd: Color, ua: Vector2, ub: Vector2, uc: Vector2, ud: Vector2) -> void:
	st.set_color(ca)
	st.set_uv(ua)
	st.add_vertex(a)
	st.set_color(cb)
	st.set_uv(ub)
	st.add_vertex(b)
	st.set_color(cc)
	st.set_uv(uc)
	st.add_vertex(c)
	st.set_color(ca)
	st.set_uv(ua)
	st.add_vertex(a)
	st.set_color(cc)
	st.set_uv(uc)
	st.add_vertex(c)
	st.set_color(cd)
	st.set_uv(ud)
	st.add_vertex(d)

func _make_kelp_cluster_mesh() -> ArrayMesh:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var rng := RandomNumberGenerator.new()
	rng.seed = 9411
	for b_i in range(5):
		var ang := float(b_i) * TAU / 5.0 + rng.randf_range(-0.3, 0.3)
		var dir := Vector3(cos(ang), 0.0, sin(ang))
		var side := Vector3(-dir.z, 0.0, dir.x)
		var h_blade := rng.randf_range(0.76, 1.0)
		var w_base := rng.randf_range(0.055, 0.085)
		var segs := 6
		var lean := rng.randf_range(0.14, 0.30)
		for s in range(segs):
			var t0 := float(s) / float(segs)
			var t1 := float(s + 1) / float(segs)
			var sway0 := sin(t0 * PI * 1.45 + float(b_i)) * 0.08
			var sway1 := sin(t1 * PI * 1.45 + float(b_i)) * 0.08
			var c0 := dir * (lean * t0) + side * sway0 + Vector3(0.0, h_blade * t0, 0.0)
			var c1 := dir * (lean * t1) + side * sway1 + Vector3(0.0, h_blade * t1, 0.0)
			var w0 := w_base * (1.0 - t0 * 0.68) * (1.0 + sin(t0 * PI * 2.0) * 0.25)
			var w1 := w_base * (1.0 - t1 * 0.68) * (1.0 + sin(t1 * PI * 2.0) * 0.25)
			var col0 := Color(0.45, 0.50, 0.38).lerp(Color(1.0, 1.05, 0.78), t0)
			var col1 := Color(0.45, 0.50, 0.38).lerp(Color(1.0, 1.05, 0.78), t1)
			_emit_colored_quad(
				st,
				c0 - side * w0, c0 + side * w0, c1 + side * w1, c1 - side * w1,
				col0, col0, col1, col1,
				Vector2(0.0, 1.0 - t0), Vector2(1.0, 1.0 - t0), Vector2(1.0, 1.0 - t1), Vector2(0.0, 1.0 - t1)
			)
	st.generate_normals()
	return st.commit()

func _make_riverweed_mesh() -> ArrayMesh:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var rng := RandomNumberGenerator.new()
	rng.seed = 9422
	for f_i in range(7):
		var ang := float(f_i) * TAU / 7.0 + rng.randf_range(-0.25, 0.25)
		var dir := Vector3(cos(ang), 0.0, sin(ang))
		var side := Vector3(-dir.z, 0.0, dir.x)
		var h_blade := rng.randf_range(0.55, 0.96)
		var w_base := rng.randf_range(0.032, 0.052)
		var segs := 4
		var spread := rng.randf_range(0.18, 0.36)
		for s in range(segs):
			var t0 := float(s) / float(segs)
			var t1 := float(s + 1) / float(segs)
			var c0 := dir * (spread * pow(t0, 1.15)) + Vector3(0.0, h_blade * t0, 0.0)
			var c1 := dir * (spread * pow(t1, 1.15)) + Vector3(0.0, h_blade * t1, 0.0)
			var w0 := w_base * (1.0 - t0 * 0.78)
			var w1 := w_base * (1.0 - t1 * 0.78)
			var col0 := Color(0.48, 0.54, 0.40).lerp(Color(0.98, 1.08, 0.76), t0)
			var col1 := Color(0.48, 0.54, 0.40).lerp(Color(0.98, 1.08, 0.76), t1)
			_emit_colored_quad(
				st,
				c0 - side * w0, c0 + side * w0, c1 + side * w1, c1 - side * w1,
				col0, col0, col1, col1,
				Vector2(0.0, 1.0 - t0), Vector2(1.0, 1.0 - t0), Vector2(1.0, 1.0 - t1), Vector2(0.0, 1.0 - t1)
			)
	st.generate_normals()
	return st.commit()

func _make_lily_pad_mesh() -> ArrayMesh:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var sectors := 18
	var rad := 0.42
	var notch_gap := deg_to_rad(28.0)
	var start_ang := notch_gap * 0.5
	var span := TAU - notch_gap
	var center_col := Color(0.96, 1.04, 0.80)
	var mid_col := Color(0.74, 0.94, 0.66)
	var rim_col := Color(0.68, 0.58, 0.42)
	for s in range(sectors):
		var u0 := float(s) / float(sectors)
		var u1 := float(s + 1) / float(sectors)
		var a0 := start_ang + u0 * span
		var a1 := start_ang + u1 * span
		var r_mid := rad * 0.55
		var p_in0 := Vector3(cos(a0) * 0.015, 0.0, sin(a0) * 0.015)
		var p_in1 := Vector3(cos(a1) * 0.015, 0.0, sin(a1) * 0.015)
		var p_m0 := Vector3(cos(a0) * r_mid, 0.002, sin(a0) * r_mid)
		var p_m1 := Vector3(cos(a1) * r_mid, 0.002, sin(a1) * r_mid)
		var p_o0 := Vector3(cos(a0) * rad, 0.016, sin(a0) * rad)
		var p_o1 := Vector3(cos(a1) * rad, 0.016, sin(a1) * rad)
		_emit_colored_quad(st, p_in0, p_in1, p_m1, p_m0, center_col, center_col, mid_col, mid_col, Vector2(0.5, 0.5), Vector2(0.5, 0.5), Vector2(u1, 0.5), Vector2(u0, 0.5))
		_emit_colored_quad(st, p_m0, p_m1, p_o1, p_o0, mid_col, mid_col, rim_col, rim_col, Vector2(u0, 0.5), Vector2(u1, 0.5), Vector2(u1, 1.0), Vector2(u0, 1.0))
	st.generate_normals()
	return st.commit()

func _make_lily_flower_mesh() -> ArrayMesh:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	# Two tiers of upturned lotus/water-lily petals + golden stamen core
	for tier in range(2):
		var count := 7 if tier == 0 else 5
		var p_len := 0.14 if tier == 0 else 0.095
		var p_w := 0.036 if tier == 0 else 0.026
		var lift := 0.045 if tier == 0 else 0.072
		var off := float(tier) * 0.45
		var base_c := Color(0.96, 0.94, 0.90)
		var tip_c := Color(1.0, 0.88, 0.92)
		for p in range(count):
			var ang := float(p) * TAU / float(count) + off
			var dir := Vector3(cos(ang), 0.0, sin(ang))
			var side := Vector3(-dir.z, 0.0, dir.x)
			var p0 := dir * 0.012 + Vector3(0.0, 0.01, 0.0)
			var p1 := dir * (p_len * 0.55) + Vector3(0.0, lift * 0.55, 0.0)
			var p2 := dir * p_len + Vector3(0.0, lift, 0.0)
			_emit_colored_quad(st, p0 - side * (p_w * 0.5), p0 + side * (p_w * 0.5), p1 + side * p_w, p1 - side * p_w, base_c, base_c, tip_c, tip_c, Vector2.ZERO, Vector2.RIGHT, Vector2.ONE, Vector2.DOWN)
			_emit_colored_quad(st, p1 - side * p_w, p1 + side * p_w, p2 + side * (p_w * 0.15), p2 - side * (p_w * 0.15), tip_c, tip_c, tip_c, tip_c, Vector2.ZERO, Vector2.RIGHT, Vector2.ONE, Vector2.DOWN)
	# Golden stamen crown
	var gold := Color(1.0, 0.84, 0.22)
	for g in range(6):
		var ang := float(g) * TAU / 6.0
		var d0 := Vector3(cos(ang), 0.0, sin(ang))
		var d1 := Vector3(cos(ang + TAU / 6.0), 0.0, sin(ang + TAU / 6.0))
		_emit_colored_quad(st, Vector3(0.0, 0.055, 0.0), d0 * 0.032 + Vector3(0.0, 0.025, 0.0), d1 * 0.032 + Vector3(0.0, 0.025, 0.0), Vector3(0.0, 0.055, 0.0), gold, gold, gold, gold, Vector2.ZERO, Vector2.RIGHT, Vector2.ONE, Vector2.DOWN)
	st.generate_normals()
	return st.commit()

func _make_submerged_stone_mesh() -> ArrayMesh:
	var sph := SphereMesh.new()
	sph.radius = 0.65
	sph.height = 0.72
	sph.radial_segments = 14
	sph.rings = 10
	var arr := sph.get_mesh_arrays()
	var verts: PackedVector3Array = arr[Mesh.ARRAY_VERTEX]
	for i in range(verts.size()):
		var v := verts[i]
		var n := TerrainMath.fbm(v.x * 2.1 + 5.7, v.z * 2.1 - 3.3, 2) - 0.5
		v.x *= 1.0 + n * 0.26
		v.z *= 1.0 - n * 0.22
		v.y *= 0.85 + absf(n) * 0.22
		verts[i] = v
	return _commit_sculpted_rock_mesh(verts, arr[Mesh.ARRAY_INDEX])

func _surface_aligned_basis(n: Vector3, yaw: float, scale_v: Vector3) -> Basis:
	var up_n := Vector3.UP.lerp(n.normalized(), 0.72).normalized()
	var ref_z := Vector3(sin(yaw), 0.0, cos(yaw))
	var right := up_n.cross(ref_z)
	if right.length_squared() < 0.0001:
		right = Vector3.RIGHT
	right = right.normalized()
	var fwd := right.cross(up_n).normalized()
	var b := Basis(right, up_n, fwd)
	return b.scaled(scale_v)

func _make_pine_cone_mesh() -> ArrayMesh:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var tiers := 4
	var segs := 6
	var h := 0.115
	for ti in range(tiers):
		var t0 := float(ti) / float(tiers)
		var t1 := float(ti + 1) / float(tiers)
		var y0 := t0 * h - 0.02
		var y1 := t1 * h - 0.02
		var r0 := 0.032 * sin((t0 * 0.85 + 0.15) * PI)
		var r1 := 0.030 * sin((t1 * 0.85 + 0.15) * PI)
		var col0 := Color(0.70, 0.56, 0.44).lerp(Color(1.0, 0.90, 0.78), t0)
		var col1 := Color(0.70, 0.56, 0.44).lerp(Color(1.0, 0.90, 0.78), t1)
		for s in range(segs):
			var a0 := float(s) / float(segs) * TAU + float(ti) * 0.52
			var a1 := float(s + 1) / float(segs) * TAU + float(ti) * 0.52
			var v0 := Vector3(cos(a0) * r0, y0, sin(a0) * r0)
			var v1 := Vector3(cos(a1) * r0, y0, sin(a1) * r0)
			var v2 := Vector3(cos(a1) * r1 * 1.15, y1, sin(a1) * r1 * 1.15)
			var v3 := Vector3(cos(a0) * r1 * 1.15, y1, sin(a0) * r1 * 1.15)
			_emit_colored_quad(st, v0, v1, v2, v3, col0, col0, col1, col1, Vector2.ZERO, Vector2.RIGHT, Vector2.ONE, Vector2.DOWN)
	st.generate_normals()
	return st.commit()

func _apply_canopy_dome_normals(mesh: ArrayMesh, cone_y_frac: float = 0.38, blend_w: float = 0.80) -> ArrayMesh:
	if mesh == null or mesh.get_surface_count() == 0:
		return mesh
	var arr := mesh.surface_get_arrays(0)
	if arr.is_empty() or not (arr[Mesh.ARRAY_VERTEX] is PackedVector3Array) or not (arr[Mesh.ARRAY_NORMAL] is PackedVector3Array):
		return mesh
	var verts: PackedVector3Array = arr[Mesh.ARRAY_VERTEX]
	var nrms: PackedVector3Array = arr[Mesh.ARRAY_NORMAL]
	if verts.is_empty() or nrms.size() != verts.size():
		return mesh
	var aabb := mesh.get_aabb()
	var center := Vector3(
		aabb.position.x + aabb.size.x * 0.5,
		aabb.position.y + aabb.size.y * cone_y_frac,
		aabb.position.z + aabb.size.z * 0.5
	)
	var out_n := PackedVector3Array()
	out_n.resize(verts.size())
	for i in range(verts.size()):
		var radial := verts[i] - center
		var dome := (radial + Vector3(0.0, aabb.size.y * 0.22, 0.0)).normalized()
		out_n[i] = nrms[i].lerp(dome, blend_w).normalized()
	arr[Mesh.ARRAY_NORMAL] = out_n
	var out_mesh := ArrayMesh.new()
	out_mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arr)
	return out_mesh

func _make_spruce_impostor_texture() -> ImageTexture:
	var w := 128
	var h := 192
	var img := Image.create(w, h, false, Image.FORMAT_RGBA8)
	img.fill(Color(0.0, 0.0, 0.0, 0.0))
	var rng := RandomNumberGenerator.new()
	rng.seed = 41077
	# Central tapered trunk
	for py in range(18, h - 4):
		var t := float(py) / float(h)
		var tw := int(round(lerpf(1.0, 4.0, t)))
		for px in range(w / 2 - tw, w / 2 + tw + 1):
			img.set_pixel(px, py, Color(0.18, 0.13, 0.09, 1.0))
	# Layered multi-tier Carpathian spruce bough silhouette
	var tiers := 22
	for ti in range(tiers):
		var frac := float(ti) / float(tiers - 1)
		var cy := lerpf(16.0, float(h) - 18.0, frac)
		var half_span := lerpf(5.0, 54.0, pow(frac, 0.78))
		var tier_h := lerpf(9.0, 18.0, frac)
		var row0 := maxi(2, int(cy - tier_h * 0.45))
		var row1 := mini(h - 4, int(cy + tier_h * 0.85))
		for py in range(row0, row1 + 1):
			var vt := clampf((float(py) - float(row0)) / maxf(1.0, float(row1 - row0)), 0.0, 1.0)
			var w_row := half_span * (0.28 + 0.72 * sin(vt * PI * 0.75))
			var x0 := maxi(2, int(float(w) * 0.5 - w_row))
			var x1 := mini(w - 3, int(float(w) * 0.5 + w_row))
			for px in range(x0, x1 + 1):
				var dx := absf(float(px) - float(w) * 0.5) / maxf(1.0, w_row)
				var jagg := sin(float(px) * 0.85 + float(ti) * 1.9) * 0.18 + rng.randf_range(-0.14, 0.14)
				if dx + jagg < 0.96:
					var shade := lerpf(0.24, 0.10, (1.0 - dx) * 0.55 + vt * 0.45) * lerpf(0.76, 1.12, 1.0 - frac * 0.35)
					var g_col := Color(shade * 0.68, shade * 1.38, shade * 0.54, 1.0)
					img.set_pixel(px, py, g_col)
	img.generate_mipmaps()
	return ImageTexture.create_from_image(img)

func _make_impostor_cross_mesh() -> ArrayMesh:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var hw := 2.4
	var hh := 9.4
	var white := Color.WHITE
	_emit_colored_quad(st, Vector3(-hw, 0.0, 0.0), Vector3(hw, 0.0, 0.0), Vector3(hw, hh, 0.0), Vector3(-hw, hh, 0.0), white, white, white, white, Vector2(0.0, 1.0), Vector2(1.0, 1.0), Vector2(1.0, 0.0), Vector2(0.0, 0.0))
	_emit_colored_quad(st, Vector3(0.0, 0.0, -hw), Vector3(0.0, 0.0, hw), Vector3(0.0, hh, hw), Vector3(0.0, hh, -hw), white, white, white, white, Vector2(0.0, 1.0), Vector2(1.0, 1.0), Vector2(1.0, 0.0), Vector2(0.0, 0.0))
	st.generate_normals()
	return st.commit()

func _spawn_distant_impostor_forest(terrain: TerrainSystem) -> void:
	if impostor_mat == null:
		return
	var imp_mesh := _make_impostor_cross_mesh()
	var grid_n := 4
	var span := 1920.0 / float(grid_n)
	var buckets := _empty_buckets(grid_n * grid_n)
	var rng_imp := RandomNumberGenerator.new()
	rng_imp.seed = 202699

	var placed := 0
	for _i in range(48000):
		var x := rng_imp.randf_range(-980.0, 980.0)
		var z := rng_imp.randf_range(-980.0, 980.0)
		if maxf(absf(x), absf(z)) < 680.0:
			continue
		if terrain.is_water_at(x, z):
			continue
		var y := terrain.get_terrain_height(x, z)
		if y < TerrainMath.WATER_Y + 1.8 or y > 54.0:
			continue
		var sl := terrain.get_terrain_slope_deg(x, z)
		if sl > 34.0:
			continue
		if TerrainMath.fbm(x * 0.015 + 7.2, z * 0.015 - 3.9, 2) < 0.34:
			continue
		var sc := rng_imp.randf_range(0.85, 1.65)
		var gx := clampi(int((x + 960.0) / span), 0, grid_n - 1)
		var gz := clampi(int((z + 960.0) / span), 0, grid_n - 1)
		var col := Color(0.62, 0.78, 0.56).lerp(Color(0.84, 0.90, 0.68), rng_imp.randf())
		(buckets[gz * grid_n + gx] as Array).append({"pos": Vector3(x, y - 0.25, z), "yaw": rng_imp.randf_range(0.0, TAU), "sc": sc, "col": col})
		placed += 1
		if placed >= 7500:
			break

	for gz in range(grid_n):
		for gx in range(grid_n):
			var items: Array = buckets[gz * grid_n + gx]
			if items.is_empty():
				continue
			var center := Vector3(-960.0 + (float(gx) + 0.5) * span, 0.0, -960.0 + (float(gz) + 0.5) * span)
			var mm := MultiMesh.new()
			mm.transform_format = MultiMesh.TRANSFORM_3D
			mm.use_colors = true
			mm.instance_count = items.size()
			mm.mesh = imp_mesh
			for idx in range(items.size()):
				var it: Dictionary = items[idx]
				var pos: Vector3 = it["pos"]
				var sc: float = float(it["sc"])
				var xf := Transform3D(Basis().rotated(Vector3.UP, float(it["yaw"])).scaled(Vector3(sc, sc * 1.04, sc)), pos - center)
				mm.set_instance_transform(idx, xf)
				mm.set_instance_color(idx, it["col"])
			var mmi := MultiMeshInstance3D.new()
			mmi.position = center
			mmi.multimesh = mm
			mmi.material_override = impostor_mat
			mmi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
			mmi.visibility_range_end = 1150.0
			add_child(mmi)


