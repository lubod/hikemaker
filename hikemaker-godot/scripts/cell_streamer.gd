class_name CellStreamer
extends Node3D
# Keeps the content of square cells around the player: computed on worker threads, turned into nodes in small
# steps on the main thread, freed when the player leaves

const FRAME_BUDGET_USEC := 2500
const MAX_RUNNING := 6

var cell_size := 128.0
var radius := 500.0 # distance from the player to the nearest point of a cell
var compute := Callable() # (cell: Vector2i) -> Variant; worker thread, reads only; null = nothing there
var spawn := Callable() # (cell: Vector2i, data: Variant) -> Node3D; main thread, may return null
var _cells := {} # Vector2i -> Node3D or null when the cell is empty
var _tasks := {} # Vector2i -> task id
var _done := {} # Vector2i -> data, written by the workers
var _lock := Mutex.new()
var _center := Vector2.INF

func setup(p_cell_size: float, p_radius: float, p_compute: Callable, p_spawn: Callable) -> CellStreamer:
	cell_size = p_cell_size
	radius = p_radius
	compute = p_compute
	spawn = p_spawn
	return self

func cell_at(p: Vector2) -> Vector2i:
	return Vector2i((p / cell_size).floor())

func cell_center(cell: Vector2i) -> Vector2:
	return (Vector2(cell) + Vector2(0.5, 0.5)) * cell_size

func loaded_cells() -> int:
	return _cells.size()

func is_idle() -> bool:
	return _tasks.is_empty()

func _distance(cell: Vector2i, p: Vector2) -> float:
	var off := (cell_center(cell) - p).abs() - Vector2.ONE * cell_size * 0.5
	return off.max(Vector2.ZERO).length()

func _wanted(p: Vector2, r: float) -> Array[Vector2i]:
	var lo := cell_at(p - Vector2(r, r))
	var hi := cell_at(p + Vector2(r, r))
	var found: Array = []
	for z in range(lo.y, hi.y + 1):
		for x in range(lo.x, hi.x + 1):
			var c := Vector2i(x, z)
			var d := _distance(c, p)
			if d <= r:
				found.append([d, c])
	found.sort_custom(func(a, b): return a[0] < b[0])
	var out: Array[Vector2i] = []
	for f in found:
		out.append(f[1])
	return out

func update(player: Vector3) -> void:
	var p := Vector2(player.x, player.z)
	_take_finished(p, FRAME_BUDGET_USEC)
	# The set of cells changes only every few metres
	if _center.distance_to(p) < 8.0 and _tasks.size() >= MAX_RUNNING:
		return
	if _center.distance_to(p) >= 8.0:
		_center = p
		for c_var in _cells.keys():
			if _distance(c_var, p) > radius + cell_size * 0.5:
				_drop(c_var)
	for c in _wanted(p, radius):
		if _tasks.size() >= MAX_RUNNING:
			break
		if not _cells.has(c) and not _tasks.has(c):
			_tasks[c] = WorkerThreadPool.add_task(_run.bind(c), false, "Stream cell")

func _run(cell: Vector2i) -> void:
	var data: Variant = compute.call(cell)
	_lock.lock()
	_done[cell] = data
	_lock.unlock()

func _take_finished(p: Vector2, budget_usec: int) -> void:
	var t0 := Time.get_ticks_usec()
	_lock.lock()
	var ready := _done.keys()
	_lock.unlock()
	for c_var in ready:
		var c: Vector2i = c_var
		if Time.get_ticks_usec() - t0 > budget_usec:
			return
		WorkerThreadPool.wait_for_task_completion(_tasks[c])
		_tasks.erase(c)
		var data: Variant = _collect(c)
		if _distance(c, p) <= radius + cell_size * 0.5:
			_add(c, data)

func _collect(cell: Vector2i) -> Variant:
	_lock.lock()
	var data: Variant = _done[cell]
	_done.erase(cell)
	_lock.unlock()
	return data

func _add(cell: Vector2i, data: Variant) -> void:
	var node: Node3D = spawn.call(cell, data) if data != null else null
	_cells[cell] = node
	if node != null and node.get_parent() == null:
		add_child(node)

func _drop(cell: Vector2i) -> void:
	var node: Node3D = _cells[cell]
	if node != null:
		node.queue_free()
	_cells.erase(cell)

# After a teleport: everything within p_radius is there before the next frame
func load_now(player: Vector3, p_radius: float) -> void:
	var p := Vector2(player.x, player.z)
	var missing: Array[Vector2i] = []
	for c in _wanted(p, minf(p_radius, radius)):
		if _tasks.has(c):
			WorkerThreadPool.wait_for_task_completion(_tasks[c])
			_tasks.erase(c)
			_add(c, _collect(c))
		elif not _cells.has(c):
			missing.append(c)
	if missing.is_empty():
		return
	_run(missing[0]) # alone, so that the threads do not run any code for the first time at once (see map_painter.gd)
	var group := WorkerThreadPool.add_group_task(func(i: int) -> void: _run(missing[i + 1]), missing.size() - 1, -1, true, "Load cells") if missing.size() > 1 else -1
	if group >= 0:
		WorkerThreadPool.wait_for_group_task_completion(group)
	for c in missing:
		_add(c, _collect(c))

# Throw away loaded cells that touch the circle; they come back with their new content
func invalidate(p: Vector2, r: float) -> void:
	for c_var in _cells.keys():
		if _distance(c_var, p) <= r:
			_drop(c_var)
	_center = Vector2.INF

func clear() -> void:
	for c in _tasks:
		WorkerThreadPool.wait_for_task_completion(_tasks[c])
	_tasks.clear()
	_done.clear()
	for c_var in _cells.keys():
		_drop(c_var)
	_center = Vector2.INF

func _exit_tree() -> void:
	# The workers use this node and the terrain
	for c in _tasks:
		WorkerThreadPool.wait_for_task_completion(_tasks[c])
	_tasks.clear()
