class_name RangeTerrain
extends RefCounted
# Reads the terrain files written by tools/build_range_map.py and builds the landscape around the map

const TILE_N := 1024
const STRIP_ROWS: Array[float] = [0.0, 0.12, 0.34, 0.66, 1.0, 1.04] # from the edge of the map to the first horizon vertices
const STRIP_CHUNK := 512 # perimeter vertices per mesh

# Inverse of pack_u16 in tools/range_dem.py; empty when the data are damaged
static func unpack(packed: PackedByteArray, width: int, count: int, base: float, step: float) -> PackedFloat32Array:
	var out := PackedFloat32Array()
	var raw := packed.decompress(count * 2, FileAccess.COMPRESSION_DEFLATE)
	if raw.size() != count * 2:
		return out
	out.resize(count)
	var first := 0
	for row in range(0, count, width):
		first = (first + raw[row] + raw[count + row] * 256) & 0xFFFF
		out[row] = base + first * step
		var v := first
		for i in range(row + 1, row + width):
			v = (v + raw[i] + raw[count + i] * 256) & 0xFFFF
			out[i] = base + v * step
	return out

# Height images of region_n vertices, row by row from the north-west; empty when any tile is missing or damaged
static func load_regions(dir: String, tiles: Vector2i, region_n: int, base: float, step: float) -> Array[Image]:
	var count := tiles.x * tiles.y
	var found: Array = []
	found.resize(count)
	var task := WorkerThreadPool.add_group_task(func(i: int) -> void:
		var packed := FileAccess.get_file_as_bytes("%s/dem_%d_%d.bin" % [dir, i % tiles.x, i / tiles.x])
		var vals := unpack(packed, TILE_N, TILE_N * TILE_N, base, step)
		if not vals.is_empty():
			found[i] = cut(Image.create_from_data(TILE_N, TILE_N, false, Image.FORMAT_RF, vals.to_byte_array()), region_n)
	, count, -1, true, "Decode terrain tiles")
	WorkerThreadPool.wait_for_group_task_completion(task)
	if found.has(null):
		return [] as Array[Image]
	var out: Array[Image] = []
	var per_tile := TILE_N / region_n
	for i in range(count * per_tile * per_tile):
		var at := Vector2i(i % (tiles.x * per_tile), i / (tiles.x * per_tile))
		out.append(found[at.y / per_tile * tiles.x + at.x / per_tile][at.y % per_tile * per_tile + at.x % per_tile])
	return out

# Square pieces of an image, row by row
static func cut(img: Image, size: int) -> Array[Image]:
	if img.get_width() == size and img.get_height() == size:
		return [img] as Array[Image]
	var out: Array[Image] = []
	for z in range(0, img.get_height(), size):
		for x in range(0, img.get_width(), size):
			out.append(img.get_region(Rect2i(x, z, size, size)))
	return out

# Coarse land up to the horizon: `rings` come from the map's metadata, finest first. Two lists of meshes: land around the map,
# and the map itself as it is drawn from afar. far_height(x, z, step) is the height of the map for a cell of that size.
static func build_horizon(dir: String, rings: Array, half: Vector2, spacing: float, base_asl: float, edge_height: Callable, far_height: Callable) -> Array:
	var around: Array[ArrayMesh] = []
	var over: Array[ArrayMesh] = []
	var hole := half
	for i in range(rings.size()):
		var ring: Dictionary = rings[i]
		var step := float(ring["step"])
		var cells := Vector2i(int(ring["cells"][0]), int(ring["cells"][1]))
		var width := cells.x + 1
		var heights := unpack(FileAccess.get_file_as_bytes("%s/%s" % [dir, ring["file"]]), width, width * (cells.y + 1), -base_asl, 0.1)
		if heights.is_empty():
			push_error("RangeTerrain: damaged %s/%s" % [dir, ring["file"]])
			return [around, over]
		var origin := -Vector2(cells) * step * 0.5
		if i == 0:
			heights = _with_map(heights, cells, origin, step, half, far_height)
			around.append_array(_edge_strip(heights, width, origin, step, half, spacing, edge_height))
			var first := Vector2i(((-half - origin) / step).round()) - Vector2i.ONE
			over = _ring(heights, cells, origin, step, first, cells - first, Vector2.ZERO)
			hole += Vector2(step, step)
		around.append_array(_ring(heights, cells, origin, step, Vector2i.ZERO, cells, hole))
		hole = -origin
	return [around, over]

# The heights of the finest ring with those of the map in its middle, where the file has none
static func _with_map(heights: PackedFloat32Array, cells: Vector2i, origin: Vector2, step: float, half: Vector2, far_height: Callable) -> PackedFloat32Array:
	var width := cells.x + 1
	var first := Vector2i(((-half - origin) / step).round())
	var last := cells - first
	var rows: Array = []
	rows.resize(cells.y + 1)
	var task := WorkerThreadPool.add_group_task(func(z: int) -> void:
		var row := heights.slice(z * width, (z + 1) * width)
		if z >= first.y and z <= last.y:
			for x in range(first.x, last.x + 1):
				row[x] = far_height.call(origin.x + x * step, origin.y + z * step, step)
		rows[z] = row
	, cells.y + 1, -1, true, "Heights of the distant land")
	WorkerThreadPool.wait_for_group_task_completion(task)
	var out := PackedFloat32Array()
	for row in rows:
		out.append_array(row)
	return out

static func _grid_normal(heights: PackedFloat32Array, width: int, rows: int, x: int, z: int, step: float) -> Vector3:
	var l := heights[z * width + maxi(0, x - 1)]
	var r := heights[z * width + mini(width - 1, x + 1)]
	var u := heights[maxi(0, z - 1) * width + x]
	var d := heights[mini(rows - 1, z + 1) * width + x]
	return Vector3(l - r, 2.0 * step, u - d).normalized()

# Cells first to last of a grid in square blocks, without those within `hole` metres of the centre
static func _ring(heights: PackedFloat32Array, cells: Vector2i, origin: Vector2, step: float, first: Vector2i, last: Vector2i, hole: Vector2) -> Array[ArrayMesh]:
	var width := cells.x + 1
	var in0 := Vector2i(((-hole - origin) / step).round())
	var in1 := cells - in0
	var block := 32
	var blocks := Vector2i(ceili(float(last.x - first.x) / block), ceili(float(last.y - first.y) / block))
	var data: Array = []
	data.resize(blocks.x * blocks.y)
	var task := WorkerThreadPool.add_group_task(func(i: int) -> void:
		var bx := first.x + i % blocks.x * block
		var bz := first.y + i / blocks.x * block
		var nx := mini(block, last.x - bx) + 1
		var nz := mini(block, last.y - bz) + 1
		var idx := PackedInt32Array()
		for z in range(nz - 1):
			for x in range(nx - 1):
				if bx + x >= in0.x and bx + x < in1.x and bz + z >= in0.y and bz + z < in1.y:
					continue
				var a := z * nx + x
				idx.append_array([a, a + 1, a + nx, a + 1, a + nx + 1, a + nx])
		if idx.is_empty():
			return
		var verts := PackedVector3Array()
		var nrms := PackedVector3Array()
		for z in range(bz, bz + nz):
			for x in range(bx, bx + nx):
				verts.append(Vector3(origin.x + x * step, heights[z * width + x], origin.y + z * step))
				nrms.append(_grid_normal(heights, width, cells.y + 1, x, z, step))
		data[i] = [verts, nrms, idx]
	, data.size(), -1, true, "Build the distant land")
	WorkerThreadPool.wait_for_group_task_completion(task)
	var out: Array[ArrayMesh] = []
	for d in data:
		if d != null:
			out.append(_mesh(d[0], d[1], d[2]))
	return out

# The band between the last terrain vertices and the first horizon vertices, dense along the edge so that no gap opens
static func _edge_strip(heights: PackedFloat32Array, width: int, origin: Vector2, step: float, half: Vector2, spacing: float, edge_height: Callable) -> Array[ArrayMesh]:
	var lo := -half
	var hi := half - Vector2(spacing, spacing)
	var olo := -half - Vector2(step, step)
	var ohi := half + Vector2(step, step)
	var n := Vector2i(((hi - lo) / spacing).round())
	var total := 2 * (n.x + n.y)
	var rows := STRIP_ROWS.size()
	var chunk_count := ceili(float(total) / STRIP_CHUNK)
	var data: Array = []
	data.resize(chunk_count)
	var task := WorkerThreadPool.add_group_task(func(ci: int) -> void:
		var verts := PackedVector3Array()
		var first := ci * STRIP_CHUNK
		var count := mini(STRIP_CHUNK, total - first) + 1
		for i in range(first, first + count):
			var k := i % total
			var t := Vector2.ZERO # position along the rectangle, 0..1 on both axes, clockwise from the north-west corner
			if k < n.x:
				t = Vector2(float(k) / n.x, 0.0)
			elif k < n.x + n.y:
				t = Vector2(1.0, float(k - n.x) / n.y)
			elif k < 2 * n.x + n.y:
				t = Vector2(1.0 - float(k - n.x - n.y) / n.x, 1.0)
			else:
				t = Vector2(0.0, 1.0 - float(k - 2 * n.x - n.y) / n.y)
			var a := lo + (hi - lo) * t
			var b := olo + (ohi - olo) * t
			var ha := float(edge_height.call(a.x, a.y))
			var hb := _sample(heights, width, (b - origin) / step)
			for r in range(rows):
				var f := STRIP_ROWS[r]
				var p := a.lerp(b, f)
				# The last row dives under the horizon mesh
				var y := lerpf(ha, hb, smoothstep(0.0, 1.0, f)) if f <= 1.0 else hb - 12.0
				verts.append(Vector3(p.x, y, p.y))
		var nrms := PackedVector3Array()
		nrms.resize(verts.size())
		for i in range(count):
			for r in range(rows):
				var along := verts[mini(count - 1, i + 1) * rows + r] - verts[maxi(0, i - 1) * rows + r]
				var across := verts[i * rows + mini(rows - 2, r + 1)] - verts[i * rows + maxi(0, mini(rows - 3, r - 1))]
				var nv := along.cross(across)
				nrms[i * rows + r] = (nv if nv.y > 0.0 else -nv).normalized()
		var idx := PackedInt32Array()
		for i in range(count - 1):
			for r in range(rows - 1):
				var q := i * rows + r
				idx.append_array([q, q + 1, q + rows, q + rows, q + 1, q + rows + 1])
		data[ci] = [verts, nrms, idx]
	, chunk_count, -1, true, "Build the edge of the map")
	WorkerThreadPool.wait_for_group_task_completion(task)
	var out: Array[ArrayMesh] = []
	for d in data:
		out.append(_mesh(d[0], d[1], d[2]))
	return out

static func _sample(heights: PackedFloat32Array, width: int, p: Vector2) -> float:
	var x := clampi(int(p.x), 0, width - 2)
	var z := clampi(int(p.y), 0, heights.size() / width - 2)
	var fx := p.x - x
	var fz := p.y - z
	var at := z * width + x
	return lerpf(lerpf(heights[at], heights[at + 1], fx), lerpf(heights[at + width], heights[at + width + 1], fx), fz)

static func _mesh(verts: PackedVector3Array, nrms: PackedVector3Array, idx: PackedInt32Array) -> ArrayMesh:
	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = verts
	arrays[Mesh.ARRAY_NORMAL] = nrms
	arrays[Mesh.ARRAY_INDEX] = idx
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	return mesh
