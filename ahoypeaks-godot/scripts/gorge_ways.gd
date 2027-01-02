class_name GorgeWays
extends CellStreamer
# Iron steps, footbridges and chains of the gorges of a real map, built around the player. Their decks are walkable
# everywhere (FerrataSystem.add_deck), only what can be seen is streamed.

const CELL := 64.0
const VIEW := 380.0
# rise: of the ends above the ground, clear: the least height over it on the way
const KINDS := {
	"planks": {"half": 0.52, "rise": 0.14, "clear": 0.16},
	"steps": {"half": 0.34, "rise": 0.14, "clear": 0.30},
	"suspension": {"half": 0.50, "rise": 0.25, "clear": 0.30},
	"road": {"half": 2.30, "rise": 0.05, "clear": 0.05}
}
const RAILED_LENGTH := 7.0 # longer footbridges, or higher ones, have railings
const RAILED_HEIGHT := 1.3

var _terrain: TerrainSystem
var _items := {} # cell -> Array of {kind, deck, side, rails} or {kind = "chain", line, side}
var _mats := {}

func setup_ways(terrain: TerrainSystem, ferrata: FerrataSystem, walkways: Array, handlines: Array) -> void:
	_terrain = terrain
	setup(CELL, VIEW, _compute_cell, _spawn_cell)
	_mats = {"wood": ferrata._timber_mat, "beam": ferrata._dark_timber_mat, "steel": ferrata._steel_mat, "chain": ferrata._cable_mat}
	var concrete := StandardMaterial3D.new()
	concrete.albedo_color = Color(0.50, 0.50, 0.48)
	concrete.roughness = 0.92
	_mats["concrete"] = concrete
	for w in walkways:
		_add_walkway(ferrata, w)
	for h in handlines:
		var line := PackedVector2Array()
		for p in h["points"]:
			line.append(Vector2(p[0], p[1]))
		(_items.get_or_add(cell_at(line[line.size() / 2]), []) as Array).append({"kind": "chain", "line": line, "side": float(h["side"])})

func _add_walkway(ferrata: FerrataSystem, w: Dictionary) -> void:
	var kind := String(w["kind"])
	var pts := PackedVector2Array()
	for p in w["points"]:
		pts.append(Vector2(p[0], p[1]))
	var deck := _deck(pts, kind)
	var half := float(KINDS[kind]["half"])
	var total := 0.0
	var high := 0.0
	for i in range(deck.size()):
		high = maxf(high, deck[i].y - _terrain.get_terrain_height(deck[i].x, deck[i].z))
		if i > 0:
			total += Vector2(deck[i].x - deck[i - 1].x, deck[i].z - deck[i - 1].z).length()
	var rails := 2 if kind in ["suspension", "road"] or (kind == "planks" and (total > RAILED_LENGTH or high > RAILED_HEIGHT)) else 0
	if kind == "planks" and rails == 2:
		half = 0.68
	var box := Rect2(Vector2(deck[0].x, deck[0].z), Vector2.ZERO)
	var segs: Array[Dictionary] = []
	var s0 := 0.0
	for i in range(deck.size() - 1):
		var a := deck[i]
		var b := deck[i + 1]
		var d := Vector2(b.x - a.x, b.z - a.z)
		box = box.expand(Vector2(b.x, b.z))
		segs.append({
			"a": a, "b": b, "dir2": d.normalized(), "right2": Vector2(-d.y, d.x).normalized(), "len2": d.length(), "half_w": half,
			"is_first": i == 0, "is_last": i == deck.size() - 2, "s0": s0
		})
		s0 += d.length()
	box = box.grow(half + 0.6)
	ferrata.add_deck({
		"id": w["id"], "name": w["name"], "kind": kind, "segs": segs, "width": half * 2.0, "half_w": half, "total_len": total, "railing_both": true, "rails": rails,
		"min_x": box.position.x, "max_x": box.end.x, "min_z": box.position.y, "max_z": box.end.y, "node": null, "col_body": null
	})
	(_items.get_or_add(cell_at(pts[pts.size() / 2]), []) as Array).append({"kind": kind, "deck": deck, "side": float(w["side"]), "rails": rails, "half": half})

# The walking surface: tight over the ground from end to end; a suspended one hangs a little
func _deck(pts: PackedVector2Array, kind: String) -> PackedVector3Array:
	var rise := float(KINDS[kind]["rise"])
	var clear := float(KINDS[kind]["clear"])
	var ground: Array[Vector3] = []
	var corner := PackedByteArray()
	for i in range(pts.size() - 1):
		var n := maxi(1, ceili(pts[i].distance_to(pts[i + 1])))
		for k in range(n + (1 if i == pts.size() - 2 else 0)):
			var q := pts[i].lerp(pts[i + 1], float(k) / n)
			ground.append(Vector3(q.x, _terrain.get_terrain_height(q.x, q.y) + clear, q.y))
			corner.append(1 if k == 0 or k == n else 0)
	ground[0].y += rise - clear
	ground[-1].y += rise - clear
	var deck := FerrataSystem._taut(ground)
	if kind == "suspension":
		var sag := minf(1.4, deck.size() * 0.035)
		for i in range(1, deck.size() - 1):
			var t := float(i) / (deck.size() - 1)
			deck[i].y = maxf(deck[i].y - sag * 4.0 * t * (1.0 - t), ground[i].y)
	# Points on straight pieces are not needed
	var out := PackedVector3Array([deck[0]])
	for i in range(1, deck.size() - 1):
		var a := out[-1]
		var span := Vector2(deck[i].x - a.x, deck[i].z - a.z).length()
		var bend := absf((deck[i + 1].y - deck[i].y) - (deck[i].y - deck[i - 1].y))
		if corner[i] == 1 or bend > 0.03 or span > 3.0:
			out.append(deck[i])
	out.append(deck[-1])
	return out

# --- one cell: meshes on a worker thread --------------------------------------------------------------------------------

func _compute_cell(cell: Vector2i) -> Variant:
	if not _items.has(cell):
		return null
	var c2 := cell_center(cell)
	var origin := Vector3(c2.x, _terrain.get_terrain_height(c2.x, c2.y), c2.y)
	var parts := {}
	for name in _mats:
		var st := SurfaceTool.new()
		st.begin(Mesh.PRIMITIVE_TRIANGLES)
		parts[name] = st
	for item in _items[cell]:
		var kind: String = item["kind"]
		if kind == "chain":
			_chain(parts, item["line"], item["side"], origin)
		elif kind == "steps":
			_steps(parts, item, origin)
		elif kind == "road":
			_road(parts, item, origin)
		else:
			_footbridge(parts, item, origin)
	var out := {}
	for name in parts:
		var arrays: Array = (parts[name] as SurfaceTool).commit_to_arrays()
		if arrays[Mesh.ARRAY_VERTEX] != null and not (arrays[Mesh.ARRAY_VERTEX] as PackedVector3Array).is_empty():
			out[name] = arrays
	return {"origin": origin, "parts": out}

func _spawn_cell(_cell: Vector2i, data: Variant) -> Node3D:
	var holder := Node3D.new()
	holder.position = data["origin"]
	for name in data["parts"]:
		var mesh := ArrayMesh.new()
		mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, data["parts"][name])
		var mi := MeshInstance3D.new()
		mi.mesh = mesh
		mi.material_override = _mats[name]
		if name == "chain":
			mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
			mi.visibility_range_end = 160.0
		holder.add_child(mi)
	return holder

static func _look(dir: Vector3) -> Basis:
	var d := dir.normalized()
	return Basis.looking_at(d, Vector3.RIGHT if absf(d.y) > 0.94 else Vector3.UP)

static func _box(st: SurfaceTool, center: Vector3, b: Basis, size: Vector3) -> void:
	var h := size * 0.5
	for axis in range(3):
		for s: float in [-1.0, 1.0]:
			var n := Vector3.ZERO
			n[axis] = s
			var u := Vector3.ZERO
			u[(axis + 1) % 3] = s
			var v := Vector3.ZERO
			v[(axis + 2) % 3] = 1.0
			st.set_normal(b * n)
			var c := [(n - u - v) * h, (n - u + v) * h, (n + u + v) * h, (n + u - v) * h]
			for k in [0, 1, 2, 0, 2, 3]:
				st.add_vertex(center + b * c[k])

static func _beam(st: SurfaceTool, a: Vector3, b: Vector3, thick: float, tall: float = -1.0) -> void:
	if a.distance_squared_to(b) > 0.0004:
		_box(st, (a + b) * 0.5, _look(b - a), Vector3(thick, tall if tall > 0.0 else thick, a.distance_to(b)))

# Every `step` metres along the deck: [point, direction, right]
static func _along(deck: PackedVector3Array, step: float) -> Array:
	var out := []
	var at := step * 0.5
	for i in range(deck.size() - 1):
		var len := deck[i].distance_to(deck[i + 1])
		var dir := (deck[i + 1] - deck[i]) / maxf(0.001, len)
		var right := Vector3(-dir.z, 0.0, dir.x).normalized()
		while at <= len:
			out.append([deck[i] + dir * at, dir, right])
			at += step
		at -= len
	return out

func _footbridge(parts: Dictionary, item: Dictionary, origin: Vector3) -> void:
	var deck: PackedVector3Array = item["deck"]
	var half: float = item["half"]
	var hangs: bool = item["kind"] == "suspension"
	for i in range(deck.size() - 1):
		var a := deck[i] - origin
		var b := deck[i + 1] - origin
		var dir := (b - a).normalized()
		var right := Vector3(-dir.z, 0.0, dir.x).normalized()
		for s: float in [-1.0, 1.0]:
			var off := right * s * (half - 0.14) - Vector3(0.0, 0.12, 0.0)
			if hangs:
				_beam(parts["chain"], a + off, b + off, 0.035)
			else:
				_beam(parts["beam"], a + off, b + off, 0.15, 0.15)
	for row in _along(deck, 0.24):
		_box(parts["wood"], row[0] - origin - Vector3(0.0, 0.03, 0.0), _look(row[1]), Vector3(half * 2.0, 0.055, 0.19))
	if hangs:
		_cables(parts, deck, half, origin)
	elif item["rails"] == 2:
		_railing(parts, "beam", deck, half, origin, 2.0, 0.08)
	else:
		_legs(parts, deck, half, origin)

func _legs(parts: Dictionary, deck: PackedVector3Array, half: float, origin: Vector3) -> void:
	for row in _along(deck, 2.4):
		for s: float in [-1.0, 1.0]:
			var top: Vector3 = row[0] + row[2] * s * (half - 0.14) - Vector3(0.0, 0.1, 0.0)
			var ground := _terrain.get_terrain_height(top.x, top.z)
			if top.y - ground < 1.6: # over deeper water the beams carry it alone
				_beam(parts["beam"], Vector3(top.x, ground - 0.3, top.z) - origin, top - origin, 0.11)

func _railing(parts: Dictionary, mat: String, deck: PackedVector3Array, half: float, origin: Vector3, step: float, thick: float) -> void:
	var posts := _along(deck, step)
	for s: float in [-1.0, 1.0]:
		var last := Vector3.INF
		for row in posts:
			var foot: Vector3 = row[0] + row[2] * s * (half - 0.04) - origin
			var head := foot + Vector3(0.0, 1.02, 0.0)
			_beam(parts[mat], foot - Vector3(0.0, 0.2, 0.0), head, thick)
			if last != Vector3.INF:
				_beam(parts[mat], last, head, thick * 0.9)
				_beam(parts[mat], last - Vector3(0.0, 0.48, 0.0), head - Vector3(0.0, 0.48, 0.0), thick * 0.7)
			last = head
	_legs(parts, deck, half, origin)

func _cables(parts: Dictionary, deck: PackedVector3Array, half: float, origin: Vector3) -> void:
	var n := deck.size() - 1
	for s: float in [-1.0, 1.0]:
		var last := Vector3.INF
		for i in range(n + 1):
			var dir := (deck[mini(n, i + 1)] - deck[maxi(0, i - 1)]).normalized()
			var right := Vector3(-dir.z, 0.0, dir.x).normalized()
			var t := absf(float(i) / n * 2.0 - 1.0)
			var foot := deck[i] + right * s * half - origin
			var head := foot + Vector3(0.0, lerpf(1.0, 1.9, t * t), 0.0)
			if i == 0 or i == n: # posts on the banks
				_beam(parts["steel"], foot - Vector3(0.0, 0.9, 0.0), head + Vector3(0.0, 0.15, 0.0), 0.13)
			else:
				_beam(parts["chain"], foot - Vector3(0.0, 0.12, 0.0), head, 0.022)
			if last != Vector3.INF:
				_beam(parts["chain"], last, head, 0.045)
				_beam(parts["chain"], last.lerp(deck[i - 1] + right * s * half - origin, 0.5), head.lerp(foot, 0.5), 0.022)
			last = head

func _road(parts: Dictionary, item: Dictionary, origin: Vector3) -> void:
	var deck: PackedVector3Array = item["deck"]
	for i in range(deck.size() - 1):
		var a := deck[i] - origin
		var b := deck[i + 1] - origin
		_box(parts["concrete"], (a + b) * 0.5 - Vector3(0.0, 0.2, 0.0), _look(b - a), Vector3(item["half"] * 2.0, 0.4, a.distance_to(b) + 0.05))
	_railing(parts, "steel", deck, item["half"], origin, 2.0, 0.06)

# Iron treads on brackets in the rock, with a chain to hold on to
func _steps(parts: Dictionary, item: Dictionary, origin: Vector3) -> void:
	var deck: PackedVector3Array = item["deck"]
	var side: float = item["side"]
	var hold := []
	for row in _along(deck, 0.56):
		var at: Vector3 = row[0]
		var wall: Vector3 = row[2] * side
		var ahead := Vector3(row[1].x, 0.0, row[1].z).normalized()
		var flat := _look(ahead)
		_box(parts["steel"], at - origin - Vector3(0.0, 0.015, 0.0), flat, Vector3(0.62, 0.03, 0.05))
		for k in range(6): # a grate of bars
			_box(parts["steel"], at - origin + ahead * (k * 0.062 - 0.155) - Vector3(0.0, 0.012, 0.0), flat, Vector3(0.60, 0.03, 0.022))
		var rock := _wall_at(at - Vector3(0.0, 0.25, 0.0), wall)
		for k: float in [-0.13, 0.13]:
			var out: Vector3 = at - wall * 0.28 + ahead * k - Vector3(0.0, 0.04, 0.0)
			if rock <= 0.6:
				var hold_at: Vector3 = at + wall * (rock + 0.1) + ahead * k
				_beam(parts["steel"], out - origin, hold_at - origin - Vector3(0.0, 0.04, 0.0), 0.028)
				_beam(parts["steel"], out - origin, hold_at - origin - Vector3(0.0, 0.42, 0.0), 0.022)
			else: # no rock near enough: the tread stands on legs
				for foot: Vector3 in [out, at + wall * 0.28 + ahead * k]:
					_beam(parts["steel"], foot - origin, Vector3(foot.x, minf(foot.y, _terrain.get_terrain_height(foot.x, foot.z)) - 0.2, foot.z) - origin, 0.028)
		hold.append([at, wall])
	var line: Array[Vector3] = []
	for i in range(0, hold.size(), 4):
		line.append(_anchor(parts, hold[i][0], hold[i][1], origin))
	if hold.size() > 1 and (hold.size() - 1) % 4 != 0:
		line.append(_anchor(parts, hold[-1][0], hold[-1][1], origin))
	_links(parts, line)

func _chain(parts: Dictionary, line: PackedVector2Array, side: float, origin: Vector3) -> void:
	var ground := PackedVector3Array()
	for p in line:
		ground.append(Vector3(p.x, _terrain.get_terrain_height(p.x, p.y), p.y))
	var held: Array[Vector3] = []
	for row in _along(ground, 2.2):
		var at := Vector3(row[0].x, _terrain.get_terrain_height(row[0].x, row[0].z), row[0].z)
		held.append(_anchor(parts, at, row[2] * side, origin))
	_links(parts, held)

# Distance from p to the rock in the direction of the wall, at most 1.5 m
func _wall_at(p: Vector3, wall: Vector3) -> float:
	for k in range(1, 11):
		var q := p + wall * k * 0.15
		if _terrain.get_terrain_height(q.x, q.z) >= q.y:
			return k * 0.15
	return 1.5

# A bolt in the rock at the height of a hand, or a post where the rock is too far
func _anchor(parts: Dictionary, feet: Vector3, wall: Vector3, origin: Vector3) -> Vector3:
	var hand := feet + Vector3(0.0, 1.05, 0.0)
	var d := _wall_at(hand, wall)
	if d < 1.5:
		var at := hand + wall * maxf(0.42, d - 0.10) - origin
		_beam(parts["steel"], at, at + wall * 0.45, 0.03)
		return at
	var foot := feet + wall * 0.72
	foot.y = minf(foot.y, _terrain.get_terrain_height(foot.x, foot.z)) - 0.2
	var top := Vector3(foot.x, hand.y, foot.z) - origin
	_beam(parts["steel"], foot - origin, top, 0.04)
	return top

func _links(parts: Dictionary, line: Array[Vector3]) -> void:
	for i in range(line.size() - 1):
		var last := line[i]
		for k in range(1, 5):
			var t := k / 4.0
			var p := line[i].lerp(line[i + 1], t) - Vector3(0.0, 0.13 * 4.0 * t * (1.0 - t), 0.0)
			_beam(parts["chain"], last, p, 0.026)
			last = p
