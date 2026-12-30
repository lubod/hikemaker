class_name RealStreams
extends CellStreamer
# Water of the streams and rivers of a real map, streamed around the player

const STREAM_CELL := 128.0
const STREAM_VIEW := 460.0
const RIVER_CELL := 256.0
const RIVER_VIEW := 2600.0 # seen from the viewpoints above
const LIFT := 0.035 # of a stream above the ground, below the trails
const SHORE := 1.4 # how far the water of a river reaches under its banks

var index := LineIndex.new()
var _terrain: TerrainSystem
var _rivers := false
var _half := PackedFloat32Array() # half width of every stream
var _lengths: Array[PackedFloat32Array] = []
var _levels: Array[PackedFloat32Array] = [] # rivers: water level and half width at every point
var _widths: Array[PackedFloat32Array] = []
var _runs := {} # cell -> Array of Vector3i(stream, first point, last point)
var _mat: ShaderMaterial

func setup_water(terrain: TerrainSystem, streams: Array, rivers: bool) -> void:
	_terrain = terrain
	_rivers = rivers
	if rivers:
		setup(RIVER_CELL, RIVER_VIEW, _compute_cell, _spawn_cell)
	else:
		setup(STREAM_CELL, STREAM_VIEW, _compute_cell, _spawn_cell)
	_mat = ShaderMaterial.new()
	_mat.shader = load("res://shaders/stream.gdshader")
	_mat.set_shader_parameter("river", rivers)
	for s_var in streams:
		if (String(s_var["kind"]) == "river") == rivers:
			_add_stream(s_var)

func _add_stream(s: Dictionary) -> void:
	var pts := PackedVector2Array()
	var levels := PackedFloat32Array()
	var widths := PackedFloat32Array()
	for p in s["points"]:
		var q := Vector2(p[0], p[1])
		if not pts.is_empty() and pts[-1].distance_to(q) < 0.1:
			continue
		pts.append(q)
		if _rivers:
			levels.append(p[2])
			widths.append(p[3])
	if pts.size() < 2:
		return
	var li := index.add(pts)
	_half.append(float(s.get("width", 1.0)) * 0.5)
	_levels.append(levels)
	_widths.append(widths)
	var lengths := PackedFloat32Array([0.0])
	var start := 0
	var cell := cell_at((pts[0] + pts[1]) * 0.5)
	for i in range(1, pts.size()):
		lengths.append(lengths[i - 1] + pts[i - 1].distance_to(pts[i]))
		var c := cell_at((pts[i - 1] + pts[i]) * 0.5)
		if c != cell:
			(_runs.get_or_add(cell, []) as Array).append(Vector3i(li, start, i - 1))
			start = i - 1
			cell = c
	(_runs.get_or_add(cell, []) as Array).append(Vector3i(li, start, pts.size() - 1))
	_lengths.append(lengths)

func _direction(pts: PackedVector2Array, i: int) -> Vector2:
	var a := (pts[i] - pts[i - 1]).normalized() if i > 0 else Vector2.ZERO
	var b := (pts[i + 1] - pts[i]).normalized() if i + 1 < pts.size() else Vector2.ZERO
	var d := (a + b).normalized()
	return d if d != Vector2.ZERO else (a if a != Vector2.ZERO else b)

func _compute_cell(cell: Vector2i) -> Variant:
	if not _runs.has(cell):
		return null
	var c2 := cell_center(cell)
	var origin := Vector3(c2.x, _terrain.get_terrain_height(c2.x, c2.y), c2.y)
	var buf := RealTrails.empty_strip()
	for run: Vector3i in _runs[cell]:
		var pts := index.lines[run.x]
		if _rivers:
			_add_river(buf, run, origin)
			continue
		var rows := []
		for i in range(run.y, run.z + 1):
			rows.append([pts[i], _direction(pts, i), _lengths[run.x][i]])
		RealTrails.drape(_terrain, buf, rows, _half[run.x] * 1.35, LIFT, 1.0, origin)
	return {"origin": origin, "strip": buf} if not (buf[4] as PackedInt32Array).is_empty() else null

# A river has a level surface from bank to bank; the banks cut its edge
func _add_river(buf: Array, run: Vector3i, origin: Vector3) -> void:
	var pts := index.lines[run.x]
	var verts: PackedVector3Array = buf[0]
	var normals: PackedVector3Array = buf[1]
	var uvs: PackedVector2Array = buf[2]
	var tangents: PackedFloat32Array = buf[3]
	var indices: PackedInt32Array = buf[4]
	for i in range(run.y, run.z + 1):
		var d := _direction(pts, i)
		var right := Vector2(-d.y, d.x)
		var side := _widths[run.x][i] + SHORE
		var base := verts.size()
		for k in range(3):
			var q := pts[i] + right * side * (k - 1.0)
			verts.append(Vector3(q.x, _levels[run.x][i], q.y) - origin)
			normals.append(Vector3.UP)
			uvs.append(Vector2(k, _lengths[run.x][i]))
			tangents.append_array([right.x, 0.0, right.y, 1.0])
			if i > run.y and k < 2:
				indices.append_array([base - 3 + k, base + k, base - 2 + k, base - 2 + k, base + k, base + 1 + k])
	buf.assign([verts, normals, uvs, tangents, indices])

func _spawn_cell(_cell: Vector2i, data: Variant) -> Node3D:
	var node := RealTrails.strip_node(data["strip"], _mat)
	node.position = data["origin"]
	return node
