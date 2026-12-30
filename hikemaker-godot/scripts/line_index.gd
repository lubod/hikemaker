class_name LineIndex
extends RefCounted
# Finds the nearest of many lines (trails, streams) through a grid of squares

const CELL := 32.0

var lines: Array[PackedVector2Array] = []
var _cells := {} # square -> PackedInt32Array of line, point pairs

func add(pts: PackedVector2Array) -> int:
	var li := lines.size()
	lines.append(pts)
	for i in range(1, pts.size()):
		var n0 := Vector2i((pts[i - 1].min(pts[i]) / CELL).floor())
		var n1 := Vector2i((pts[i - 1].max(pts[i]) / CELL).floor())
		for nz in range(n0.y, n1.y + 1):
			for nx in range(n0.x, n1.x + 1):
				var k := Vector2i(nx, nz)
				var list: PackedInt32Array = _cells.get(k, PackedInt32Array())
				list.append(li)
				list.append(i - 1)
				_cells[k] = list
	return li

# Is any line closer than r to p?
func is_near(p: Vector2, r: float) -> bool:
	var r2 := r * r
	var lo := Vector2i(((p - Vector2(r, r)) / CELL).floor())
	var hi := Vector2i(((p + Vector2(r, r)) / CELL).floor())
	for z in range(lo.y, hi.y + 1):
		for x in range(lo.x, hi.x + 1):
			var list: PackedInt32Array = _cells.get(Vector2i(x, z), PackedInt32Array())
			for i in range(0, list.size(), 2):
				var pts := lines[list[i]]
				var k := list[i + 1]
				if Geometry2D.get_closest_point_to_segment(p, pts[k], pts[k + 1]).distance_squared_to(p) < r2:
					return true
	return false

# The nearest place on a line within r metres: {point, line, segment, distance}; empty when there is none
func closest(p: Vector2, r: float) -> Dictionary:
	var best := {}
	var best_d := r
	var lo := Vector2i(((p - Vector2(r, r)) / CELL).floor())
	var hi := Vector2i(((p + Vector2(r, r)) / CELL).floor())
	for z in range(lo.y, hi.y + 1):
		for x in range(lo.x, hi.x + 1):
			var list: PackedInt32Array = _cells.get(Vector2i(x, z), PackedInt32Array())
			for i in range(0, list.size(), 2):
				var pts := lines[list[i]]
				var k := list[i + 1]
				var q := Geometry2D.get_closest_point_to_segment(p, pts[k], pts[k + 1])
				var d := q.distance_to(p)
				if d < best_d:
					best_d = d
					best = {"point": q, "line": list[i], "segment": k, "distance": d}
	return best
