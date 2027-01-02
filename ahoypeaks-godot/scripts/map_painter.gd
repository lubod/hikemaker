class_name MapPainter
extends RefCounted
# Paints any part of the tourist map (relief, land cover, contours, water) into an image on worker threads

const LIGHT := Vector3(-0.62, 0.64, -0.45)
const MEADOW := Color(0.56, 0.72, 0.46)
const FOREST := Color(0.41, 0.58, 0.36)
const DWARF := Color(0.66, 0.64, 0.47)
const ROCK := Color(0.65, 0.66, 0.68)
const SNOW := Color(0.92, 0.94, 0.96)
const WATER := Color(0.24, 0.56, 0.72)
const CONTOUR := Color(0.36, 0.25, 0.14)
const GRID := Color(0.18, 0.22, 0.20)

var terrain: TerrainSystem
var contour_minor := 5.0
var contour_major := 20.0
var grid_step := 200.0

# rect in world metres; safe to call from a worker thread
func paint(rect: Rect2, size: Vector2i, urgent: bool = false) -> Image:
	var step := rect.size / Vector2(size)
	# One row and column more than the picture has, for slopes and contours
	var h_rows: Array = []
	h_rows.resize(size.y + 1)
	_parallel(size.y + 1, urgent, func(y: int) -> void:
		var row := PackedFloat32Array()
		row.resize(size.x + 1)
		var wz := rect.position.y + (y + 0.5) * step.y
		for x in range(size.x + 1):
			row[x] = terrain.get_terrain_height(rect.position.x + (x + 0.5) * step.x, wz)
		h_rows[y] = row)
	var rows: Array = []
	rows.resize(size.y)
	_parallel(size.y, urgent, func(y: int) -> void: rows[y] = _paint_row(y, size.x, rect, step, h_rows[y], h_rows[y + 1]))
	var data := PackedByteArray()
	for r in rows:
		data.append_array(r)
	return Image.create_from_data(size.x, size.y, false, Image.FORMAT_RGB8, data)

# Painting in the background must not hold up the loading of the land around the player
func _parallel(n: int, urgent: bool, body: Callable) -> void:
	WorkerThreadPool.wait_for_group_task_completion(WorkerThreadPool.add_group_task(body, n, -1 if urgent else 4, urgent, "Paint map"))

func _paint_row(y: int, w: int, rect: Rect2, step: Vector2, h0: PackedFloat32Array, h1: PackedFloat32Array) -> PackedByteArray:
	var out := PackedByteArray()
	out.resize(w * 3)
	var light := LIGHT.normalized()
	var wz := rect.position.y + (y + 0.5) * step.y
	var off := terrain.elevation_offset_m if terrain.is_real_tatry_map() else 0.0
	var minor := contour_minor if step.x < contour_minor * 0.45 else 0.0
	var major := contour_major if step.x < contour_major * 0.18 else 0.0
	var grid := grid_step if step.x < grid_step * 0.02 else grid_step * 5.0
	for x in range(w):
		var wx := rect.position.x + (x + 0.5) * step.x
		var col := WATER
		if not terrain.is_water_at(wx, wz):
			var h := h0[x]
			var dx := (h0[x + 1] - h) / step.x
			var dz := (h1[x] - h) / step.y
			var shade := clampf(0.56 + Vector3(-dx, 1.0, -dz).normalized().dot(light) * 0.56, 0.42, 1.18)
			col = _ground(wx, wz, h, off, sqrt(dx * dx + dz * dz)) * shade
			var asl := h + off
			if major > 0.0 and _crosses(asl, h0[x + 1] + off, h1[x] + off, major):
				col = col.lerp(CONTOUR, 0.55)
			elif minor > 0.0 and _crosses(asl, h0[x + 1] + off, h1[x] + off, minor):
				col = col.lerp(CONTOUR, 0.24)
			if fposmod(wx, grid) < step.x or fposmod(wz, grid) < step.y:
				col = col.lerp(GRID, 0.16)
		out[x * 3] = int(clampf(col.r, 0.0, 1.0) * 255.0)
		out[x * 3 + 1] = int(clampf(col.g, 0.0, 1.0) * 255.0)
		out[x * 3 + 2] = int(clampf(col.b, 0.0, 1.0) * 255.0)
	return out

func _crosses(a: float, b: float, c: float, step: float) -> bool:
	var k := floorf(a / step)
	return k != floorf(b / step) or k != floorf(c / step)

func _ground(wx: float, wz: float, h: float, off: float, slope: float) -> Color:
	var col: Color
	if terrain.is_real_tatry_map():
		var asl := h + off
		# No match here: Godot 4.8 crashes when several threads reach a match for the first time at once
		var cover: int = terrain.get_cover(wx, wz)
		if cover == TerrainSystem.COVER_FOREST:
			col = FOREST
		elif cover == TerrainSystem.COVER_SCRUB:
			col = FOREST.lerp(DWARF, 0.55)
		elif cover == TerrainSystem.COVER_ROCK or cover == TerrainSystem.COVER_SCREE:
			col = ROCK.lerp(SNOW, clampf((asl - 2100.0) / 500.0, 0.0, 0.8))
		else:
			col = MEADOW.lerp(DWARF, clampf((asl - 1300.0) / 500.0, 0.0, 0.8))
	elif h < 16.0:
		col = MEADOW.lerp(FOREST, clampf((h - 9.0) / 7.0, 0.0, 1.0))
	elif h < 34.0:
		col = FOREST.lerp(DWARF, clampf((h - 16.0) / 18.0, 0.0, 1.0))
	elif h < 58.0:
		col = DWARF.lerp(ROCK, clampf((h - 34.0) / 24.0, 0.0, 1.0))
	else:
		col = ROCK.lerp(SNOW, clampf((h - 58.0) / 28.0, 0.0, 1.0))
	# Granite shows on steep slopes
	return col.lerp(ROCK * 0.90, clampf((slope - 0.75) * 0.75, 0.0, 0.72))
