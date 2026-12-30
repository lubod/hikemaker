class_name RealNature
extends Node3D
# Forest, dwarf pines, rocks and ground plants of a real map. What stands where follows from the position alone
# (a jittered grid and a hash), so any part of the map can be computed at any time and nothing has to be stored.
# Around the player everything is drawn from exact lists sorted by distance; farther away whole cells are drawn
# and their shader hides the plants that the near lists already show.

enum { TREE, BUSH, ROCK, FERN, SHRUB, GRASS, FLOWER, KINDS }
const SPACING: Array[float] = [6.4, 3.0, 11.0, 5.0, 6.5, 1.8, 4.0] # grid step of every kind in metres
# Chance that something stands at a point of the grid, by land cover: unknown, forest, scrub, grass, scree, rock, field, built
const SHARE: Array[Array] = [
	[0.0, 0.94, 0.02, 0.012, 0.0, 0.0, 0.006, 0.10],
	[0.0, 0.0, 0.80, 0.012, 0.03, 0.01, 0.0, 0.0],
	[0.0, 0.07, 0.10, 0.10, 0.62, 0.34, 0.0, 0.0],
	[0.0, 0.42, 0.10, 0.02, 0.0, 0.0, 0.0, 0.0],
	[0.0, 0.22, 0.24, 0.10, 0.02, 0.0, 0.03, 0.10],
	[0.0, 0.16, 0.45, 0.72, 0.14, 0.04, 0.50, 0.40],
	[0.0, 0.05, 0.14, 0.34, 0.03, 0.0, 0.20, 0.15]
]
const ITEM := 16 # floats per plant: 3 x 4 transform and colour, the layout of MultiMesh.buffer
const BLOCK := 64.0
const BLOCK_VIEW := 100.0
const FAR_CELL := 128.0
const FAR_VIEW := 420.0
const FOREST_CELL := 512.0
const FOREST_VIEW := 3000.0
const ZONE_CELL := 32.0
const SECTORS := 6
const REBUILD_M := 4.0
# Sets of the near lists: kind, name of the mesh, from and to distance in metres; the first two are the shapes of a tree
const NEAR_SETS := [
	[TREE, "tree_a", 0.0, 90.0], [TREE, "tree_b", 0.0, 90.0],
	[BUSH, "bush", 0.0, 70.0],
	[ROCK, "rock_scan", 0.0, 26.0], [ROCK, "rock", 26.0, 90.0],
	[FERN, "fern", 0.0, 42.0], [SHRUB, "shrub", 0.0, 60.0], [GRASS, "grass", 0.0, 52.0], [FLOWER, "flower", 0.0, 40.0]
]

var trails: RealTrails
var streams: LineIndex
var _terrain: TerrainSystem
var _meshes := {} # name -> [Mesh, Material or null for the materials of the mesh]
var _rock_hull := PackedVector3Array() # corners of a boulder, for its collisions
var _zones := {} # ZONE_CELL square -> Array of [Vector2 centre, radius, reason]
var _blocks: CellStreamer
var _far: CellStreamer
var _forest: CellStreamer
var _block_data := {} # cell of _blocks -> Array of buffers by kind; also cells asked for by the collisions
var _trunks := {} # block -> Array of the colliders of its trees
var _near_nodes := {} # "set/sector" -> MultiMeshInstance3D
var _near_task := -1
var _near_result := {}
var _near_center := Vector2.INF
var _near_wanted := Vector2.INF
var _near_blocks := -1
var _near_scale := 1.0
var _draw_scans := true
var _far_mats: Array[ShaderMaterial] = []

func setup(terrain: TerrainSystem, meshes: Dictionary, far_mats: Array[ShaderMaterial]) -> void:
	_terrain = terrain
	_meshes = meshes
	_rock_hull = ((meshes["rock_scan"][0] as Mesh).create_convex_shape(true, true) as ConvexPolygonShape3D).points
	_far_mats = far_mats
	_blocks = CellStreamer.new().setup(BLOCK, BLOCK_VIEW, _compute_block, _spawn_block)
	_far = CellStreamer.new().setup(FAR_CELL, FAR_VIEW, _compute_far, _spawn_far)
	_forest = CellStreamer.new().setup(FOREST_CELL, FOREST_VIEW, _compute_forest, _spawn_forest)
	for s in [_blocks, _far, _forest]:
		add_child(s)
	for i in range(NEAR_SETS.size()):
		for k in range(SECTORS):
			var mmi := MultiMeshInstance3D.new()
			var mesh_def: Array = _meshes[NEAR_SETS[i][1]]
			mmi.material_override = mesh_def[1]
			# Trees cast the shadow of their simple distant shape, see forest_far.gdshader
			mmi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON if NEAR_SETS[i][0] in [BUSH, ROCK] else GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
			mmi.gi_mode = GeometryInstance3D.GI_MODE_DISABLED
			add_child(mmi)
			_near_nodes[Vector2i(i, k)] = mmi

# --- where things stand -----------------------------------------------------------------------------------------------

# Plants of one kind in a square, relative to its centre (heights stay absolute). Runs on worker threads.
func plants(kind: int, center: Vector2, size: float) -> PackedFloat32Array:
	var out := PackedFloat32Array()
	var step := SPACING[kind]
	var lo := center - Vector2.ONE * size * 0.5
	var hi := center + Vector2.ONE * size * 0.5
	var i0 := Vector2i((lo / step).floor()) - Vector2i.ONE
	var i1 := Vector2i((hi / step).ceil()) + Vector2i.ONE
	var limit := _terrain.half_world - Vector2.ONE * 8.0
	for gz in range(i0.y, i1.y):
		for gx in range(i0.x, i1.x):
			var h := (gx * 73856093) ^ (gz * 19349663) ^ ((kind + 1) * 83492791)
			h = ((h ^ (h >> 13)) * 1274126177) & 0x7FFFFFFFFFFF
			h = ((h ^ (h >> 17)) * 668265263) & 0x7FFFFFFFFFFF
			h ^= h >> 15
			var r0 := (h & 1023) / 1023.0
			var r1 := ((h >> 10) & 1023) / 1023.0
			var x := (gx + 0.1 + 0.8 * r0) * step
			var z := (gz + 0.1 + 0.8 * r1) * step
			if x < lo.x or x >= hi.x or z < lo.y or z >= hi.y or absf(x) > limit.x or absf(z) > limit.y:
				continue
			_add_plant(out, kind, x, z, center, ((h >> 20) & 1023) / 1023.0, ((h >> 30) & 1023) / 1023.0, h >> 40)
	return out

func _add_plant(out: PackedFloat32Array, kind: int, x: float, z: float, center: Vector2, chance: float, r2: float, bits: int) -> void:
	var cover := _terrain.get_cover(x, z)
	if chance > SHARE[kind][cover]:
		return
	var y := _terrain.get_terrain_height(x, z)
	var asl := y + _terrain.elevation_offset_m
	var r3 := (bits & 127) / 127.0 # the bits left in the hash
	var sc := 1.0
	var gap := 1.6 # free width beside a trail
	# No match in what runs on threads, see map_painter.gd
	if kind == TREE:
		# Smaller towards the timber line; the last ones stand among the dwarf pines
		if asl > 1720.0:
			return
		sc = (0.85 + 0.95 * r2) * lerpf(1.0, 0.50, clampf((asl - 1320.0) / 280.0, 0.0, 1.0))
		gap = 1.4 + 1.6 * sc # the lowest boughs reach 2.7 m
	elif kind == BUSH:
		sc = (0.70 + 0.55 * r2) * lerpf(1.0, 0.60, clampf((asl - 1700.0) / 250.0, 0.0, 1.0))
		gap = 1.0 + 1.3 * sc
	elif kind == ROCK:
		sc = 0.45 + 1.7 * r2 * r2 * r2 + (1.4 if r3 > 0.96 else 0.0)
		gap = 1.2 + 2.0 * sc # the stretched boulder reaches 1.9 m
	elif kind == FERN:
		if asl > 1600.0:
			return
		sc = 0.6 + 0.6 * r2
	elif kind == SHRUB:
		sc = 0.5 + 0.6 * r2
	elif kind == GRASS:
		sc = 0.7 + 0.7 * r2
		gap = 1.1
	elif kind == FLOWER:
		sc = 0.75 + 0.6 * r2
		gap = 1.1
	var p := Vector2(x, z)
	if (trails != null and trails.is_near(p, gap)) or (streams != null and streams.is_near(p, 0.8 if kind >= ROCK else 1.6)) or _in_zone(p, sc if kind <= ROCK else 0.0) or _terrain.is_water_at(x, z):
		return
	var n := _terrain.get_terrain_normal(x, z)
	var steep := 1.0 - n.y
	if steep > (0.30 if kind == TREE else (0.36 if kind == BUSH else 0.26)):
		return
	var yaw := r3 * TAU
	var b := Basis(Vector3.UP, yaw)
	var col := Color.WHITE
	if kind == TREE:
		# Every tenth tree above 1200 m is a larch
		var larch := asl > 1200.0 and (bits & 15) == 0
		col = Color(1.05, 1.24, 0.60) if larch else Color(0.72, 1.00, 0.66).lerp(Color(0.92, 1.12, 0.74), r3)
		col.a = (bits >> 4) & 1 # which of the two shapes
		b = b.scaled(Vector3(sc, sc * (0.88 + 0.36 * r3), sc))
		y -= 0.22 + steep * 1.4
	elif kind == BUSH:
		col = Color(0.80, 1.06, 0.66).lerp(Color(1.05, 1.22, 0.74), r3)
		b = _on_slope(n, yaw, 0.6).scaled(Vector3(sc, sc * (0.70 + 0.35 * r3), sc))
		y -= 0.12
	elif kind == ROCK:
		col = Color(0.60, 0.61, 0.62).lerp(Color(0.80, 0.79, 0.77), r2)
		b = _on_slope(n, yaw, 1.0) * Basis.from_scale(Vector3(sc, sc * (0.6 + 0.5 * r3), sc * (0.8 + 0.5 * r2)))
		y -= 0.24 * sc
		if sc > 1.0: # a large boulder reaches over the bends of the slope, no side of it may hang in the air
			var gap_under := 0.0
			for rim: Vector3 in [b.x, -b.x, b.z, -b.z]:
				gap_under = maxf(gap_under, y + rim.y * 1.15 - _terrain.get_terrain_height(x + rim.x * 1.15, z + rim.z * 1.15))
			y -= minf(gap_under, 0.7 * sc)
	elif kind == FERN:
		col = Color(0.54, 0.90, 0.48)
		b = _on_slope(n, yaw, 1.0).scaled(Vector3.ONE * sc)
	elif kind == SHRUB:
		col = Color(0.45, 0.72, 0.42).lerp(Color(0.62, 0.86, 0.50), r3)
		b = _on_slope(n, yaw, 1.0).scaled(Vector3.ONE * sc)
		y -= 0.08
	elif kind == GRASS:
		col = Color(0.62, 0.88, 0.44).lerp(Color(0.86, 0.84, 0.50), clampf((asl - 1300.0) / 700.0 + r3 * 0.4 - 0.2, 0.0, 1.0))
		b = _on_slope(n, yaw, 1.0).scaled(Vector3.ONE * sc)
	elif kind == FLOWER:
		col = Color(0.95, 0.92, 0.65).lerp(Color(0.90, 0.65, 0.95), r3)
		b = _on_slope(n, yaw, 1.0).scaled(Vector3.ONE * sc)
	out.append_array([b.x.x, b.y.x, b.z.x, x - center.x, b.x.y, b.y.y, b.z.y, y, b.x.z, b.y.z, b.z.z, z - center.y, col.r, col.g, col.b, col.a])

func _on_slope(n: Vector3, yaw: float, lean: float) -> Basis:
	var up := Vector3.UP.lerp(n, lean).normalized()
	var side := up.cross(Vector3(sin(yaw), 0.0, cos(yaw))).normalized()
	return Basis(side, up, side.cross(up))

# --- places without plants ---------------------------------------------------------------------------------------------

func add_zone(p: Vector2, radius: float, reason: String) -> void:
	var lo := Vector2i(((p - Vector2.ONE * radius) / ZONE_CELL).floor())
	var hi := Vector2i(((p + Vector2.ONE * radius) / ZONE_CELL).floor())
	for z in range(lo.y, hi.y + 1):
		for x in range(lo.x, hi.x + 1):
			(_zones.get_or_add(Vector2i(x, z), []) as Array).append([p, radius, reason])
	_refresh(p, radius)

func remove_zones(reason: String) -> void:
	var gone := {}
	for list in _zones.values():
		for zone in list.filter(func(q): return q[2] == reason):
			gone[zone[0]] = zone[1]
			list.erase(zone)
	for p in gone:
		_refresh(p, gone[p])

func _refresh(p: Vector2, radius: float) -> void:
	for s in [_blocks, _far, _forest]:
		if s.loaded_cells() > 0:
			s.clear()
	_block_data.clear()
	_trunks.clear()
	_near_blocks = -1

func _in_zone(p: Vector2, margin: float) -> bool:
	for zone in _zones.get(Vector2i((p / ZONE_CELL).floor()), []):
		if p.distance_to(zone[0]) < float(zone[1]) + margin:
			return true
	return false

# --- cells ---------------------------------------------------------------------------------------------------------------

func _compute_block(cell: Vector2i) -> Variant:
	var c := _blocks.cell_center(cell)
	var bufs: Array = []
	for kind in range(KINDS):
		bufs.append(plants(kind, c, BLOCK))
	var hulls: Array[PackedVector3Array] = []
	for i in range(0, bufs[ROCK].size(), ITEM):
		hulls.append(_transform(bufs[ROCK], i) * _rock_hull)
	return {"bufs": bufs, "hulls": hulls}

func _transform(b: PackedFloat32Array, i: int) -> Transform3D:
	return Transform3D(Vector3(b[i], b[i + 4], b[i + 8]), Vector3(b[i + 1], b[i + 5], b[i + 9]), Vector3(b[i + 2], b[i + 6], b[i + 10]), Vector3(b[i + 3], b[i + 7], b[i + 11]))

func _spawn_block(cell: Vector2i, data: Variant) -> Node3D:
	_block_data[cell] = data["bufs"]
	_near_blocks = -1
	var body := StaticBody3D.new()
	var c := _blocks.cell_center(cell)
	body.position = Vector3(c.x, 0.0, c.y)
	body.tree_exiting.connect(func() -> void: _block_data.erase(cell))
	body.collision_layer = 2
	body.collision_mask = 0
	for hull in data["hulls"]:
		var shape := ConvexPolygonShape3D.new()
		shape.points = hull
		var col := CollisionShape3D.new()
		col.shape = shape
		body.add_child(col)
	return body

func _compute_far(cell: Vector2i) -> Variant:
	var c := _far.cell_center(cell)
	var out := {}
	for pair in [[TREE, "tree_far"], [BUSH, "bush_far"], [ROCK, "rock_far"]]:
		var buf := plants(pair[0], c, FAR_CELL)
		if not buf.is_empty():
			out[pair[1]] = buf
	return out if not out.is_empty() else null

func _spawn_far(cell: Vector2i, data: Variant) -> Node3D:
	var c := _far.cell_center(cell)
	var holder := Node3D.new()
	holder.position = Vector3(c.x, 0.0, c.y)
	for name in data:
		var mmi := _multimesh_node(name, data[name], FAR_CELL * 0.5 + 6.0, 16.0)
		mmi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON if name == "tree_far" else GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		holder.add_child(mmi)
	return holder

func _compute_forest(cell: Vector2i) -> Variant:
	var buf := plants(TREE, _forest.cell_center(cell), FOREST_CELL)
	return null if buf.is_empty() else buf

func _spawn_forest(cell: Vector2i, data: Variant) -> Node3D:
	var c := _forest.cell_center(cell)
	var mmi := _multimesh_node("tree_card", data, FOREST_CELL * 0.5 + 6.0, 18.0)
	mmi.position = Vector3(c.x, 0.0, c.y)
	mmi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	return mmi

func _multimesh_node(mesh_name: String, buf: PackedFloat32Array, half: float, tall: float) -> MultiMeshInstance3D:
	var mmi := MultiMeshInstance3D.new()
	mmi.multimesh = _multimesh(mesh_name, buf)
	mmi.material_override = _meshes[mesh_name][1]
	mmi.custom_aabb = _bounds(buf, half, tall)
	mmi.gi_mode = GeometryInstance3D.GI_MODE_DISABLED # as solid blocks the trees would make the forest black inside
	return mmi

func _multimesh(mesh_name: String, buf: PackedFloat32Array) -> MultiMesh:
	var mm := MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	mm.use_colors = true
	mm.mesh = _meshes[mesh_name][0]
	mm.instance_count = buf.size() / ITEM
	mm.buffer = buf
	return mm

func _bounds(buf: PackedFloat32Array, half: float, tall: float) -> AABB:
	var lo := INF
	var hi := -INF
	for i in range(7, buf.size(), ITEM * (4 if buf.size() > 4000 else 1)):
		lo = minf(lo, buf[i])
		hi = maxf(hi, buf[i])
	return AABB(Vector3(-half, lo - 12.0, -half), Vector3(half * 2.0, hi - lo + tall + 24.0, half * 2.0))

# --- around the player ----------------------------------------------------------------------------------------------------

func update(player: Vector3) -> void:
	_blocks.update(player)
	_far.update(player)
	_forest.update(player)
	if _near_task >= 0:
		if not WorkerThreadPool.is_task_completed(_near_task):
			return
		WorkerThreadPool.wait_for_task_completion(_near_task)
		_near_task = -1
		_show_near()
	var p := Vector2(player.x, player.z)
	if _near_wanted.distance_to(p) > REBUILD_M or _near_blocks != _block_data.size():
		_start_near(p)

func load_now(player: Vector3, everything: bool = true) -> void:
	_blocks.load_now(player, BLOCK_VIEW if everything else 40.0)
	if not everything:
		return
	_far.load_now(player, FAR_VIEW)
	_forest.load_now(player, 900.0)
	if _near_task >= 0:
		WorkerThreadPool.wait_for_task_completion(_near_task)
	_start_near(Vector2(player.x, player.z))
	WorkerThreadPool.wait_for_task_completion(_near_task)
	_near_task = -1
	_show_near()

func _start_near(p: Vector2) -> void:
	_near_wanted = p
	_near_blocks = _block_data.size()
	var blocks := []
	for cell in _block_data:
		blocks.append([_blocks.cell_center(cell) - p, _block_data[cell]])
	_near_task = WorkerThreadPool.add_task(_sort_near.bind(blocks, _near_scale, _draw_scans), true, "Plants around the player")

func _sort_near(blocks: Array, reach: float, scans: bool) -> void:
	var out := {}
	for i in range(NEAR_SETS.size()):
		var kind: int = NEAR_SETS[i][0]
		var lo: float = NEAR_SETS[i][2]
		var hi: float = NEAR_SETS[i][3]
		if String(NEAR_SETS[i][1]).ends_with("_scan"):
			hi = hi * reach if scans else 0.0
		elif lo > 0.0:
			lo = lo * reach if scans else 0.0
		elif kind >= FERN:
			hi *= reach
		var sectors: Array[PackedFloat32Array] = []
		for k in range(SECTORS):
			sectors.append(PackedFloat32Array())
		for block in blocks:
			var off: Vector2 = block[0]
			if off.length() > hi + BLOCK * 0.71:
				continue
			var buf: PackedFloat32Array = block[1][kind]
			for at in range(0, buf.size(), ITEM):
				var x := buf[at + 3] + off.x
				var z := buf[at + 11] + off.y
				var d := sqrt(x * x + z * z)
				if d < lo or d >= hi or (kind == TREE and int(buf[at + 15]) != i):
					continue
				var item := buf.slice(at, at + ITEM)
				item[3] = x
				item[11] = z
				sectors[int((atan2(z, x) / TAU + 0.5) * SECTORS) % SECTORS].append_array(item)
		for k in range(SECTORS):
			out[Vector2i(i, k)] = sectors[k]
	_near_result = out

func _show_near() -> void:
	_near_center = _near_wanted
	for key in _near_result:
		var mmi: MultiMeshInstance3D = _near_nodes[key]
		var buf: PackedFloat32Array = _near_result[key]
		mmi.visible = not buf.is_empty()
		if buf.is_empty():
			mmi.multimesh = null
			continue
		mmi.position = Vector3(_near_center.x, 0.0, _near_center.y)
		mmi.multimesh = _multimesh(NEAR_SETS[key.x][1], buf)
	_near_result = {}
	for mat in _far_mats:
		mat.set_shader_parameter("u_center", _near_center)

func set_quality(preset: String) -> void:
	_draw_scans = preset != "low"
	_near_scale = {"ultra": 1.3, "high": 1.0, "laptop": 0.7, "low": 0.6}.get(preset, 1.0)
	_near_blocks = -1

# --- collisions --------------------------------------------------------------------------------------------------------------

# Rocks that would stand in a trail, for the tests: [position, reach] of every one within a square block
func rocks_on_trails(cell: Vector2i) -> Array:
	var out := []
	var c := _blocks.cell_center(cell)
	var buf := plants(ROCK, c, BLOCK)
	for i in range(0, buf.size(), ITEM):
		var xf := _transform(buf, i)
		var reach := 0.0
		for v in _rock_hull:
			reach = maxf(reach, _flat(xf.basis * v).length())
		var p := c + _flat(xf.origin)
		if trails.is_near(p, reach + 0.3):
			out.append([p, reach])
	return out

static func _flat(v: Vector3) -> Vector2:
	return Vector2(v.x, v.z)

# Trunks around a point in the format of NatureSystem; rocks are physical bodies
func colliders(p: Vector2, reach: float) -> Array:
	var out := []
	var lo := _blocks.cell_at(p - Vector2.ONE * reach)
	var hi := _blocks.cell_at(p + Vector2.ONE * reach)
	for cz in range(lo.y, hi.y + 1):
		for cx in range(lo.x, hi.x + 1):
			for col in _block_trunks(Vector2i(cx, cz)):
				if absf(col["x"] - p.x) < reach and absf(col["z"] - p.y) < reach:
					out.append(col)
	return out

func _block_trunks(cell: Vector2i) -> Array:
	if _trunks.has(cell):
		return _trunks[cell]
	var c := _blocks.cell_center(cell)
	var buf: PackedFloat32Array = _block_data[cell][TREE] if _block_data.has(cell) else plants(TREE, c, BLOCK)
	var out := []
	for i in range(0, buf.size(), ITEM):
		var sc := Vector3(buf[i], buf[i + 4], buf[i + 8]).length()
		out.append({"kind": "cyl", "x": buf[i + 3] + c.x, "z": buf[i + 11] + c.y, "r": 0.40 * sc, "top_y": buf[i + 7] + 8.0 * sc, "hit": "tree", "climbable": false, "cleared": {}})
	if _trunks.size() > 256:
		_trunks.clear()
	_trunks[cell] = out
	return out

func _exit_tree() -> void:
	if _near_task >= 0:
		WorkerThreadPool.wait_for_task_completion(_near_task)
		_near_task = -1
