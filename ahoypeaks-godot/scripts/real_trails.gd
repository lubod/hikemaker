class_name RealTrails
extends CellStreamer
# Trail surface, KST markers and signposts of a real map, streamed around the player

const CELL := 128.0
const VIEW := 620.0
const ROW_STEP := 6.0 # longest piece of a trail in metres
const LIFT := 0.05 # of the trail above the ground
const MARKER_STEP := 25.0
const ALPINE_ASL := 1520.0 # above it trails are laid with granite
const ROWS := {
	"asphalt": {"half": 1.85, "skirt": 0.70},
	"dirt": {"half": 0.80, "skirt": 0.70},
	"stone": {"half": 0.75, "skirt": 0.75},
	"gorge": {"half": 0.36, "skirt": 0.34}
}

var _trail_system: TrailSystem
var _terrain: TerrainSystem
var _points: Array[PackedVector2Array] = []
var _lengths: Array[PackedFloat32Array] = [] # distance of every point from the start of its trail
var _asphalt := PackedByteArray()
var _runs := {} # cell -> Array of Vector3i(trail, first point, last point)
var _markers := {} # cell -> Array of {pos, fwd, side, colors, asphalt, alt}
var _posts := {} # cell -> Array of signposts
var _on_aids := {} # Vector2i(trail, first point of a piece) that leads over a ladder or a footbridge
var _oneway := PackedByteArray()
var _index := LineIndex.new()
var _streams: LineIndex
var _mats := {}
var _marker_mat: StandardMaterial3D
var _marker_meshes := {}

func setup_network(trail_system: TrailSystem, terrain: TerrainSystem, trails: Array, signposts: Array, streams: LineIndex = null) -> void:
	_trail_system = trail_system
	_streams = streams
	_terrain = terrain
	setup(CELL, VIEW, _compute_cell, _spawn_cell)
	_mats = {
		"asphalt": trail_system._make_ribbon_mat("asphalt", "cobble", Color(0.76, 0.78, 0.80), Color(0.68, 0.68, 0.66), 0.75),
		"dirt": trail_system._make_ribbon_mat("dirt", "cobble", Color(1.06, 0.90, 0.68), Color(0.82, 0.76, 0.64), 0.85),
		"stone": trail_system._make_ribbon_mat("cobble", "rock", Color(0.86, 0.83, 0.78), Color(0.62, 0.61, 0.60), 0.80)
	}
	_mats["gorge"] = _mats["stone"]
	for mat in _mats.values():
		(mat as ShaderMaterial).set_shader_parameter("ragged_edge", true)
	_marker_mat = StandardMaterial3D.new()
	_marker_mat.vertex_color_use_as_albedo = true
	_marker_mat.roughness = 0.68
	var taken := {} # the small maps draw shared ways once per route
	for tr_var in trails:
		_index_trail(tr_var, taken)
	for sp_var in signposts:
		var c := cell_at(Vector2(float(sp_var["x"]), float(sp_var["z"])))
		(_posts.get_or_add(c, []) as Array).append(sp_var)

func _index_trail(tr: Dictionary, taken: Dictionary) -> void:
	var pts := PackedVector2Array()
	for p_var in tr.get("points", []):
		var p := Vector2(float(p_var[0]), float(p_var[1]))
		if pts.is_empty() or pts[-1].distance_to(p) > 0.25 or tr.has("gaps"): # those count the points
			pts.append(p)
	if pts.size() < 2:
		return
	var ti := _points.size()
	var is_road := String(tr.get("surface", "dirt")) == "asphalt"
	var lengths := PackedFloat32Array([0.0])
	var gap := PackedByteArray() # 1 for every piece that is not drawn on the ground
	gap.resize(pts.size() - 1)
	for g in tr.get("gaps", []):
		for i in range(int(g[0]), int(g[1])):
			gap[i] = 1
			_on_aids[Vector2i(ti, i)] = true
	var run_start := 0
	var run_cell := cell_at((pts[0] + pts[1]) * 0.5)
	for i in range(1, pts.size()):
		lengths.append(lengths[i - 1] + pts[i - 1].distance_to(pts[i]))
		var c := cell_at((pts[i - 1] + pts[i]) * 0.5)
		if c != run_cell or (i > 1 and gap[i - 1] != gap[i - 2]):
			if gap[i - 2] == 0:
				(_runs.get_or_add(run_cell, []) as Array).append(Vector3i(ti, run_start, i - 1))
			run_start = i - 1
			run_cell = c
	if gap[gap.size() - 1] == 0:
		(_runs.get_or_add(run_cell, []) as Array).append(Vector3i(ti, run_start, pts.size() - 1))
	_index.add(pts)
	_oneway.append(1 if tr.get("oneway", false) else 0)
	_points.append(pts)
	_lengths.append(lengths)
	_asphalt.append(1 if is_road else 0)

	var colors: Array = []
	for col in tr.get("colors", [tr.get("color", "")]):
		if TrailSystem.KST_COLORS.has(col):
			colors.append(String(col))
	if colors.is_empty():
		return
	var at := minf(8.0, lengths[-1] * 0.5)
	var seg := 1
	var count := 0
	while at < lengths[-1]:
		while lengths[seg] < at:
			seg += 1
		var a := pts[seg - 1]
		var b := pts[seg]
		var p := a.lerp(b, (at - lengths[seg - 1]) / (lengths[seg] - lengths[seg - 1]))
		at += MARKER_STEP
		var spot := Vector2i((p / 10.0).round())
		if taken.has(spot):
			continue
		taken[spot] = true
		count += 1
		if _on_aids.has(Vector2i(ti, seg - 1)):
			continue
		var fwd := (b - a).normalized()
		var side := 1.0 if count % 2 == 0 else -1.0
		var gorge := bool(tr.get("oneway", false))
		var off := Vector2(-fwd.y, fwd.x) * (2.35 if is_road else (1.05 if gorge else 1.60))
		if _streams != null and _streams.is_near(p + off * side, 1.0):
			side = -side
		var pos := p + off * side
		(_markers.get_or_add(cell_at(pos), []) as Array).append({"pos": pos, "fwd": fwd, "alt": count % 2 == 0, "colors": colors, "gorge": gorge})

# Is any trail closer than r to p?
func is_near(p: Vector2, r: float) -> bool:
	return _index.is_near(p, r)

# The nearest place on a trail within r metres, or p itself when there is none
func closest_point(p: Vector2, r: float) -> Vector2:
	return _index.closest(p, r).get("point", p)

# Does somebody at p who moves in the direction dir go the wrong way through a gorge?
func is_against_oneway(p: Vector2, dir: Vector2) -> bool:
	var at := _index.closest(p, 3.0)
	if at.is_empty() or _oneway[at["line"]] == 0:
		return false
	var pts := _points[at["line"]]
	return dir.normalized().dot((pts[at["segment"] + 1] - pts[at["segment"]]).normalized()) < -0.4

# Pieces of the one-way trails for the arrows on the map
func oneway_lines() -> Array[PackedVector2Array]:
	var out: Array[PackedVector2Array] = []
	for i in range(_points.size()):
		if _oneway[i] == 1:
			out.append(_points[i])
	return out

func all_signposts() -> Array:
	var out := []
	for list in _posts.values():
		out.append_array(list)
	return out

# Every trail as [points, is asphalt], for painting the ground
func painted_lines() -> Array:
	var out := []
	for i in range(_points.size()):
		var from := 0
		for k in range(1, _points[i].size()):
			var last := k == _points[i].size() - 1
			var here := _on_aids.has(Vector2i(i, k - 1))
			if last or here != _on_aids.has(Vector2i(i, k)):
				if not here:
					out.append([_points[i].slice(from, k + 1), _asphalt[i] == 1])
				from = k
	return out

# --- one cell: arrays on a worker thread, nodes on the main thread --------------------------------------------------

func _compute_cell(cell: Vector2i) -> Variant:
	if not _runs.has(cell) and not _markers.has(cell) and not _posts.has(cell):
		return null
	var c2 := cell_center(cell)
	var origin := Vector3(c2.x, _terrain.get_terrain_height(c2.x, c2.y), c2.y)
	var bufs := {}
	for run in _runs.get(cell, []):
		_add_run(bufs, run, origin)
	var marks := {} # "kind|color+color" -> MultiMesh buffer
	for m_var in _markers.get(cell, []):
		var m: Dictionary = m_var
		var p: Vector2 = m["pos"]
		if _terrain.is_water_at(p.x, p.y):
			continue
		var h := _terrain.get_terrain_height(p.x, p.y)
		var asl := h + _terrain.elevation_offset_m
		var kind := "post"
		if m["gorge"]:
			kind = "rock"
		elif asl >= 2050.0:
			kind = "pole" if m["alt"] else "rock"
		elif asl >= 1560.0:
			kind = "rock" if m["alt"] else "post"
		var fwd: Vector2 = m["fwd"]
		var b := Basis(Vector3.UP, atan2(fwd.x, fwd.y))
		var o := Vector3(p.x, h, p.y) - origin
		var key := "%s|%s" % [kind, "+".join(m["colors"])]
		var buf: PackedFloat32Array = marks.get(key, PackedFloat32Array())
		buf.append_array([b.x.x, b.y.x, b.z.x, o.x, b.x.y, b.y.y, b.z.y, o.y, b.x.z, b.y.z, b.z.z, o.z])
		marks[key] = buf
	return {"origin": origin, "ribbons": bufs, "markers": marks}

func _add_run(bufs: Dictionary, run: Vector3i, origin: Vector3) -> void:
	var pts := _points[run.x]
	var rows: Array = [] # [point, direction, distance, kind]
	for i in range(run.y, run.z):
		var a := pts[i]
		var b := pts[i + 1]
		var len := a.distance_to(b)
		var sub := maxi(1, ceili(len / ROW_STEP))
		for k in range(sub + (1 if i == run.z - 1 else 0)):
			var t := float(k) / sub
			# The direction turns smoothly through the corners
			var dir := (b - a) / len
			if k == 0 and i > 0:
				dir = (dir + (a - pts[i - 1]).normalized()).normalized()
			elif k == sub and i + 2 < pts.size():
				dir = (dir + (pts[i + 2] - b).normalized()).normalized()
			if dir == Vector2.ZERO:
				dir = (b - a) / len
			var p := a.lerp(b, t)
			var kind := "asphalt"
			if _oneway[run.x] == 1:
				kind = "gorge"
			elif _asphalt[run.x] == 0:
				kind = "stone" if _terrain.get_terrain_height(p.x, p.y) + _terrain.elevation_offset_m >= ALPINE_ASL else "dirt"
			rows.append([p, dir, _lengths[run.x][i] + len * t, kind])
	var first := 0
	for i in range(1, rows.size()):
		if rows[i][3] != rows[first][3] or i == rows.size() - 1:
			_add_strip(bufs, rows, first, i, origin)
			first = i

func _add_strip(bufs: Dictionary, rows: Array, from: int, to: int, origin: Vector3) -> void:
	var kind: String = rows[from][3]
	if not bufs.has(kind):
		bufs[kind] = empty_strip()
	drape(_terrain, bufs[kind], rows.slice(from, to + 1), float(ROWS[kind]["half"]) + float(ROWS[kind]["skirt"]), LIFT, 0.45, origin)

static func empty_strip() -> Array:
	return [PackedVector3Array(), PackedVector3Array(), PackedVector2Array(), PackedFloat32Array(), PackedInt32Array()]

# Lays a strip, `side` metres to both sides of the rows [point, direction, distance], over the ground. It is cut along
# the edges of the terrain triangles, so every piece lies flat on exactly one of them.
static func drape(terrain: TerrainSystem, buf: Array, rows: Array, side: float, lift: float, v_scale: float, origin: Vector3) -> void:
	var verts: PackedVector3Array = buf[0]
	var normals: PackedVector3Array = buf[1]
	var uvs: PackedVector2Array = buf[2]
	var tangents: PackedFloat32Array = buf[3]
	var indices: PackedInt32Array = buf[4]
	for i in range(rows.size() - 1):
		var p0: Vector2 = rows[i][0]
		var p1: Vector2 = rows[i + 1][0]
		var d0: Vector2 = rows[i][1]
		var d1: Vector2 = rows[i + 1][1]
		var r0 := Vector2(-d0.y, d0.x) * side # going north it points east, so the strip faces up
		var r1 := Vector2(-d1.y, d1.x) * side
		var v0 := float(rows[i][2]) * v_scale
		var v1 := float(rows[i + 1][2]) * v_scale
		var pieces: Array = [
			[PackedVector2Array([p0 - r0, p1 - r1, p0 + r0]), PackedVector2Array([Vector2(0.0, v0), Vector2(0.0, v1), Vector2(2.0, v0)])],
			[PackedVector2Array([p0 + r0, p1 - r1, p1 + r1]), PackedVector2Array([Vector2(2.0, v0), Vector2(0.0, v1), Vector2(2.0, v1)])]
		]
		for axis: Vector2 in [Vector2(1.0, 0.0), Vector2(0.0, 1.0), Vector2(1.0, -1.0)]:
			pieces = _cut(pieces, axis, terrain.vertex_spacing)
		var right := (r0 + r1).normalized()
		for piece in pieces:
			var pts: PackedVector2Array = piece[0]
			var mid := (pts[0] + pts[1] + pts[2]) / 3.0
			if terrain.is_water_at(mid.x, mid.y):
				continue
			var base := verts.size()
			for j in range(pts.size()):
				var q := pts[j]
				var n := terrain.get_terrain_normal(q.x, q.y)
				var tan_v := Vector3(right.x, 0.0, right.y)
				tan_v = (tan_v - n * tan_v.dot(n)).normalized()
				verts.append(Vector3(q.x, terrain.get_terrain_height(q.x, q.y) + lift, q.y) - origin)
				normals.append(n)
				uvs.append(piece[1][j])
				tangents.append_array([tan_v.x, tan_v.y, tan_v.z, 1.0])
				if j >= 2:
					indices.append_array([base, base + j - 1, base + j])
	buf.assign([verts, normals, uvs, tangents, indices])

# Cuts convex polygons [points, texture coordinates] by the lines where dot(point, axis) is a multiple of step
static func _cut(polys: Array, axis: Vector2, step: float) -> Array:
	var out := []
	for poly in polys:
		var pts: PackedVector2Array = poly[0]
		var uvs: PackedVector2Array = poly[1]
		while true:
			var d := PackedFloat32Array()
			var lo := INF
			var hi := -INF
			for p in pts:
				var v := p.dot(axis)
				d.append(v)
				lo = minf(lo, v)
				hi = maxf(hi, v)
			var line := ceilf((lo + 0.02) / step) * step
			if line > hi - 0.02:
				break
			var below := [PackedVector2Array(), PackedVector2Array()]
			var above := [PackedVector2Array(), PackedVector2Array()]
			for i in range(pts.size()):
				var k := (i + 1) % pts.size()
				if d[i] <= line:
					below[0].append(pts[i])
					below[1].append(uvs[i])
				if d[i] >= line:
					above[0].append(pts[i])
					above[1].append(uvs[i])
				if (d[i] < line and d[k] > line) or (d[i] > line and d[k] < line):
					var t := (line - d[i]) / (d[k] - d[i])
					var p := pts[i].lerp(pts[k], t)
					var uv := uvs[i].lerp(uvs[k], t)
					for part in [below, above]:
						part[0].append(p)
						part[1].append(uv)
			out.append(below)
			pts = above[0]
			uvs = above[1]
		out.append([pts, uvs])
	return out

func _spawn_cell(cell: Vector2i, data: Variant) -> Node3D:
	var holder := Node3D.new()
	holder.position = data["origin"]
	for kind in data["ribbons"]:
		var buf: Array = data["ribbons"][kind]
		if (buf[4] as PackedInt32Array).is_empty():
			continue
		holder.add_child(strip_node(buf, _mats[kind]))
	for key_var in data["markers"]:
		var buf: PackedFloat32Array = data["markers"][key_var]
		var mm := MultiMesh.new()
		mm.transform_format = MultiMesh.TRANSFORM_3D
		mm.mesh = _marker_mesh(key_var)
		mm.instance_count = buf.size() / 12
		mm.buffer = buf
		var mmi := MultiMeshInstance3D.new()
		mmi.multimesh = mm
		mmi.material_override = _marker_mat
		mmi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		mmi.visibility_range_end = 360.0 if String(key_var).begins_with("pole") else 280.0
		holder.add_child(mmi)
	for sp_var in _posts.get(cell, []):
		var sp: Dictionary = sp_var
		var arrows: Array = []
		for ar in sp.get("arrows", []):
			arrows.append({"text": String(ar["text"]), "color": String(ar["color"]), "target": Vector2(float(ar["target"][0]), float(ar["target"][1]))})
		var post := _trail_system.make_signpost(float(sp["x"]), float(sp["z"]), float(sp.get("yaw", 0.25)), arrows, String(sp.get("title", "")))
		post.position -= holder.position
		holder.add_child(post)
	return holder

static func strip_node(buf: Array, mat: Material) -> MeshInstance3D:
	var arr := []
	arr.resize(Mesh.ARRAY_MAX)
	arr[Mesh.ARRAY_VERTEX] = buf[0]
	arr[Mesh.ARRAY_NORMAL] = buf[1]
	arr[Mesh.ARRAY_TEX_UV] = buf[2]
	arr[Mesh.ARRAY_TANGENT] = buf[3]
	arr[Mesh.ARRAY_INDEX] = buf[4]
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arr)
	var mi := MeshInstance3D.new()
	mi.mesh = mesh
	mi.material_override = mat
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	return mi

func _marker_mesh(key: String) -> ArrayMesh:
	if _marker_meshes.has(key):
		return _marker_meshes[key]
	var kind := key.get_slice("|", 0)
	var colors: Array[Color] = []
	for c in key.get_slice("|", 1).split("+"):
		colors.append(TrailSystem.KST_COLORS[c])
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	if kind == "rock":
		var grey := Color(0.30, 0.30, 0.29)
		_stone(st, Vector3(0.0, 0.22, 0.0), Vector3(0.95, 1.05, 0.52), grey)
		var h := 0.34 if colors.size() == 1 else 0.60 / colors.size()
		for i in range(colors.size()):
			_blaze(st, Vector3(0.0, (0.45 if colors.size() == 1 else 0.10 + h * (colors.size() - i - 0.5)), 0.0), Vector3(0.44, h * 0.94, 0.55), colors[i])
	else:
		var pole := kind == "pole"
		var height := 2.45 if pole else 1.72
		var thick := 0.12 if pole else 0.15
		var stripe := 0.54 if pole else 0.38
		if colors.size() > 1:
			stripe = 0.27
		_box(st, Vector3(0.0, height * 0.5 - 0.12, 0.0), Vector3(thick, height + 0.24, thick), Color(0.54, 0.42, 0.28) if pole else Color(0.46, 0.34, 0.22))
		for i in range(colors.size()):
			_blaze(st, Vector3(0.0, height - 0.12 - stripe * 0.5 - i * (stripe + 0.05), 0.0), Vector3(thick + 0.018, stripe, thick + 0.018), colors[i])
	_marker_meshes[key] = st.commit()
	return _marker_meshes[key]

# A rough standing stone with flat faces towards both directions of the trail
func _stone(st: SurfaceTool, center: Vector3, size: Vector3, color: Color) -> void:
	var rng := RandomNumberGenerator.new()
	rng.seed = 77
	var rings: Array = []
	for level in range(4):
		var t := level / 3.0
		var w: float = [0.50, 0.46, 0.36, 0.20][level]
		var ring := PackedVector3Array()
		for c in [[-1.0, -0.6], [-0.5, -1.0], [0.5, -1.0], [1.0, -0.6], [1.0, 0.6], [0.5, 1.0], [-0.5, 1.0], [-1.0, 0.6]]:
			ring.append(center + Vector3(c[0] * size.x * w * rng.randf_range(0.88, 1.08), (t - 0.5) * size.y + rng.randf_range(-0.04, 0.04), c[1] * size.z * 0.5))
		rings.append(ring)
	for level in range(3):
		for i in range(8):
			var k := (i + 1) % 8
			_facet(st, [rings[level][i], rings[level][k], rings[level + 1][k], rings[level + 1][i]], color * rng.randf_range(0.85, 1.15))
	for i in range(1, 7):
		_facet(st, [rings[3][0], rings[3][i], rings[3][i + 1]], color * 1.1)

func _facet(st: SurfaceTool, pts: Array, color: Color) -> void:
	st.set_color(Color(color, 1.0))
	st.set_normal(((pts[2] - pts[0]) as Vector3).cross(pts[1] - pts[0]).normalized())
	for i in range(1, pts.size() - 1):
		for p in [pts[0], pts[i], pts[i + 1]]:
			st.add_vertex(p)

# White, colour, white
func _blaze(st: SurfaceTool, center: Vector3, size: Vector3, color: Color) -> void:
	var white := Color(0.95, 0.94, 0.91)
	var third := Vector3(size.x, size.y / 3.0, size.z)
	_box(st, center - Vector3(0.0, third.y, 0.0), third, white)
	_box(st, center, third, color)
	_box(st, center + Vector3(0.0, third.y, 0.0), third, white)

func _box(st: SurfaceTool, center: Vector3, size: Vector3, color: Color) -> void:
	var h := size * 0.5
	var pts: Array[Vector3] = []
	for s in [[-1, -1, -1], [1, -1, -1], [1, 1, -1], [-1, 1, -1], [-1, -1, 1], [1, -1, 1], [1, 1, 1], [-1, 1, 1]]:
		pts.append(center + h * Vector3(s[0], s[1], s[2]))
	for f in [[0, 1, 2, 3, Vector3(0, 0, -1)], [5, 4, 7, 6, Vector3(0, 0, 1)], [4, 0, 3, 7, Vector3(-1, 0, 0)],
			[1, 5, 6, 2, Vector3(1, 0, 0)], [3, 2, 6, 7, Vector3(0, 1, 0)], [4, 5, 1, 0, Vector3(0, -1, 0)]]:
		st.set_color(color)
		st.set_normal(f[4])
		for k in [0, 1, 2, 0, 2, 3]:
			st.add_vertex(pts[f[k]])
