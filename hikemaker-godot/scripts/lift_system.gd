class_name LiftSystem
extends Node3D
# Cable cars and chair lifts of a real map: towers, ropes, end stations and cabins that keep moving

# Metres: rope from the middle, usual tower, rope over the ground, cabin below the rope, rope over a platform, between cabins
const KINDS := {
	"gondola": {"off": 2.9, "base": 13.0, "clear": 8.6, "hang": 4.4, "end": 5.6, "speed": 5.0, "gap": 95.0, "roof": Vector3(9.5, 0.5, 15.0)},
	"chair": {"off": 2.1, "base": 9.0, "clear": 6.4, "hang": 3.4, "end": 4.4, "speed": 2.6, "gap": 32.0, "roof": Vector3(6.6, 0.4, 10.0)}
}
const STEP := 5.0 # metres between the stored points of a rope
const MAX_TOWER := 55.0
const TOWER_VIEW := 3200.0
const CABIN_VIEW := 1400.0
const SMOOTH_VIEW := 450.0 # cabins farther away move only every few frames

var lifts: Array[Dictionary] = []
var _terrain: TerrainSystem
var _trails: RealTrails
var _steel := StandardMaterial3D.new()
var _paint := StandardMaterial3D.new()
var _rope := StandardMaterial3D.new()
var _shaft: CylinderMesh
var _frame := 0

func setup(terrain: TerrainSystem, trails: RealTrails) -> void:
	_terrain = terrain
	_trails = trails
	_steel.albedo_color = Color(0.56, 0.59, 0.60)
	_steel.metallic = 0.45
	_steel.roughness = 0.55
	_paint.vertex_color_use_as_albedo = true
	_paint.roughness = 0.5
	_rope.albedo_color = Color(0.10, 0.10, 0.11)
	_rope.cull_mode = BaseMaterial3D.CULL_DISABLED
	_shaft = CylinderMesh.new()
	_shaft.top_radius = 0.34
	_shaft.bottom_radius = 0.62
	_shaft.height = 1.0
	_shaft.radial_segments = 10
	_shaft.rings = 1

func add_lift(spec: Dictionary, nature: RealNature) -> void:
	var kind: Dictionary = KINDS[spec["kind"]]
	var pts: Array[Vector2] = []
	for p in spec["points"]:
		pts.append(Vector2(p[0], p[1]))
	var tops := _tower_tops(pts, kind)
	var root := Node3D.new()
	var origin := (tops[0] + tops[tops.size() - 1]) * 0.5
	root.position = origin
	add_child(root)

	var path := _rope_path(tops)
	var body := StaticBody3D.new()
	body.collision_layer = 2
	body.collision_mask = 0
	root.add_child(body)
	_add_towers(root, body, pts, tops, origin, kind)
	_add_ropes(root, path, origin, kind["off"])
	for k in [0, tops.size() - 1]:
		var inward := pts[1] - pts[0] if k == 0 else pts[k - 1] - pts[k]
		_add_station(root, body, tops[k], inward.normalized(), origin, kind)
	# No trees under the ropes
	for i in range(0, path.size(), 2):
		nature.add_zone(Vector2(path[i].x, path[i].z), 4.0 + float(kind["off"]), "lift")

	var length := (path.size() - 1) * STEP
	var mm := MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	mm.mesh = _cabin_mesh(spec["kind"], int(spec.get("seats", 4)))
	mm.instance_count = maxi(2, int(2.0 * length / float(kind["gap"])))
	var cabins := MultiMeshInstance3D.new()
	cabins.multimesh = mm
	cabins.material_override = _paint
	cabins.gi_mode = GeometryInstance3D.GI_MODE_DISABLED
	var box := AABB(path[0] - origin, Vector3.ZERO)
	for p in path:
		box = box.expand(p - origin)
	cabins.custom_aabb = box.grow(8.0)
	root.add_child(cabins)
	var lift := {
		"name": spec["name"], "kind": spec["kind"], "points": pts, "path": path, "origin": origin, "length": length, "off": kind["off"],
		"speed": kind["speed"], "cabins": cabins, "area": Rect2(pts[0], Vector2.ZERO).expand(pts[pts.size() - 1]), "tops": tops
	}
	lifts.append(lift)
	_move_cabins(lift, 0.0)

# Tops of the towers, high enough to keep the cabins off the ground everywhere between them
func _tower_tops(pts: Array[Vector2], kind: Dictionary) -> Array[Vector3]:
	var n := pts.size()
	var ground := PackedFloat32Array()
	var h := PackedFloat32Array()
	for i in range(n):
		ground.append(_terrain.get_terrain_height(pts[i].x, pts[i].y))
		h.append(kind["end"] if i == 0 or i == n - 1 else kind["base"])
	for _round in range(14):
		var fine := true
		for i in range(n - 1):
			var span := pts[i].distance_to(pts[i + 1])
			for k in range(1, int(span / 6.0)):
				var t := k * 6.0 / span
				var q := pts[i].lerp(pts[i + 1], t)
				var rope := lerpf(ground[i] + h[i], ground[i + 1] + h[i + 1], t) - _sag(span) * 4.0 * t * (1.0 - t)
				# Close to a station the cabins come down to the platform
				var to_end := minf(span * t if i == 0 else 1e9, span * (1.0 - t) if i == n - 2 else 1e9)
				var lack := minf(kind["clear"], float(kind["end"]) - 0.4 + to_end * 0.12) - (rope - _terrain.get_terrain_height(q.x, q.y))
				if lack > 0.05:
					fine = false
					if i > 0:
						h[i] = minf(MAX_TOWER, h[i] + lack * lerpf(1.2, 0.4, t))
					if i < n - 2:
						h[i + 1] = minf(MAX_TOWER, h[i + 1] + lack * lerpf(0.4, 1.2, t))
		if fine:
			break
	var out: Array[Vector3] = []
	for i in range(n):
		out.append(Vector3(pts[i].x, ground[i] + h[i], pts[i].y))
	return out

func _sag(span: float) -> float:
	return span * 0.012

# The line of the ropes in even steps
func _rope_path(tops: Array[Vector3]) -> PackedVector3Array:
	var fine := PackedVector3Array()
	for i in range(tops.size() - 1):
		var span := Vector2(tops[i].x, tops[i].z).distance_to(Vector2(tops[i + 1].x, tops[i + 1].z))
		var n := maxi(2, int(span / 2.0))
		for k in range(n):
			var t := k / float(n)
			fine.append(tops[i].lerp(tops[i + 1], t) - Vector3(0.0, _sag(span) * 4.0 * t * (1.0 - t), 0.0))
	fine.append(tops[tops.size() - 1])
	var out := PackedVector3Array([fine[0]])
	var left := STEP
	for i in range(fine.size() - 1):
		var seg := fine[i].distance_to(fine[i + 1])
		var at := left
		while at <= seg:
			out.append(fine[i].lerp(fine[i + 1], at / seg))
			at += STEP
		left = at - seg
	return out

func _side(a: Vector3, b: Vector3) -> Vector3:
	return Vector3(a.z - b.z, 0.0, b.x - a.x).normalized()

func _add_towers(root: Node3D, body: StaticBody3D, pts: Array[Vector2], tops: Array[Vector3], origin: Vector3, kind: Dictionary) -> void:
	var n := tops.size() - 2
	if n < 1:
		return
	var shafts := MultiMesh.new()
	shafts.transform_format = MultiMesh.TRANSFORM_3D
	shafts.mesh = _shaft
	shafts.instance_count = n
	var heads := MultiMesh.new()
	heads.transform_format = MultiMesh.TRANSFORM_3D
	heads.mesh = _head_mesh(kind["off"])
	heads.instance_count = n
	for i in range(1, n + 1):
		var foot := _terrain.get_terrain_height(pts[i].x, pts[i].y) - 2.0
		var tall := tops[i].y - 0.35 - foot
		var at := tops[i] - origin
		var thick := clampf(tall / 14.0, 0.9, 2.2)
		shafts.set_instance_transform(i - 1, Transform3D(Basis.from_scale(Vector3(thick, tall, thick)), Vector3(at.x, foot + tall * 0.5 - origin.y, at.z)))
		var side := _side(tops[i - 1], tops[i + 1])
		heads.set_instance_transform(i - 1, Transform3D(Basis(side, Vector3.UP, side.cross(Vector3.UP)), at))
		var col := CollisionShape3D.new()
		var cyl := CylinderShape3D.new()
		cyl.radius = 0.62 * thick
		cyl.height = tall
		col.shape = cyl
		col.position = Vector3(at.x, foot + tall * 0.5 - origin.y, at.z)
		body.add_child(col)
	for part in [[shafts, _steel], [heads, _paint]]:
		var mmi := MultiMeshInstance3D.new()
		mmi.multimesh = part[0]
		mmi.material_override = part[1]
		mmi.visibility_range_end = TOWER_VIEW
		root.add_child(mmi)

func _add_ropes(root: Node3D, path: PackedVector3Array, origin: Vector3, off: float) -> void:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	for i in range(path.size() - 1):
		var side := _side(path[i], path[i + 1])
		for s in [-off, off]:
			var a: Vector3 = path[i] - origin + side * s
			var b: Vector3 = path[i + 1] - origin + side * s
			# Two crossed strips look like a rope from every side
			for w: Vector3 in [side * 0.045, Vector3.UP * 0.045]:
				for v: Vector3 in [a - w, b - w, b + w, a - w, b + w, a + w]:
					st.set_normal(Vector3.UP)
					st.add_vertex(v)
	var mi := MeshInstance3D.new()
	mi.mesh = st.commit()
	mi.material_override = _rope
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	mi.gi_mode = GeometryInstance3D.GI_MODE_DISABLED
	root.add_child(mi)

# A roof on four pillars over the big wheel; hikers can walk through
func _add_station(root: Node3D, body: StaticBody3D, top: Vector3, inward: Vector2, origin: Vector3, kind: Dictionary) -> void:
	var fwd := Vector3(inward.x, 0.0, inward.y)
	var basis := Basis(fwd.cross(Vector3.UP), Vector3.UP, -fwd)
	var roof: Vector3 = kind["roof"]
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	_box(st, Vector3(0.0, 2.4, 0.0), roof, Color(0.20, 0.23, 0.26))
	_box(st, Vector3(0.0, 1.8, 0.0), Vector3(roof.x * 0.94, 0.8, roof.z * 0.94), Color(0.80, 0.80, 0.78))
	_box(st, Vector3(0.0, 0.0, 0.0), Vector3(float(kind["off"]) * 2.0, 0.22, float(kind["off"]) * 2.0), Color(0.62, 0.16, 0.12))
	_box(st, Vector3(0.0, 0.8, 0.0), Vector3(0.7, 1.6, 0.7), Color(0.42, 0.44, 0.46))
	for sx in [-0.5, 0.5]:
		for sz in [-0.40, 0.40]:
			var local := Vector3(roof.x * sx * 0.92, 0.0, roof.z * sz)
			var world := top + basis * local
			if _trails.is_near(Vector2(world.x, world.z), 1.8):
				continue
			var foot := _terrain.get_terrain_height(world.x, world.z) - 1.5 - top.y
			var size := Vector3(0.55, 1.5 - foot, 0.55)
			_box(st, local + Vector3(0.0, foot + size.y * 0.5, 0.0), size, Color(0.60, 0.60, 0.58))
			var col := CollisionShape3D.new()
			var shape := BoxShape3D.new()
			shape.size = size
			col.shape = shape
			col.transform = Transform3D(basis, world - origin + Vector3(0.0, foot + size.y * 0.5, 0.0))
			body.add_child(col)
	var mi := MeshInstance3D.new()
	mi.mesh = st.commit()
	mi.material_override = _paint
	mi.transform = Transform3D(basis, top - origin)
	mi.visibility_range_end = TOWER_VIEW
	root.add_child(mi)

func _head_mesh(off: float) -> ArrayMesh:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	_box(st, Vector3(0.0, 0.28, 0.0), Vector3(off * 2.0 + 0.8, 0.34, 0.42), Color(0.56, 0.59, 0.60))
	for s in [-off, off]:
		_box(st, Vector3(s, -0.06, 0.0), Vector3(0.22, 0.34, 2.6), Color(0.16, 0.17, 0.18))
	return st.commit()

func _cabin_mesh(kind: String, seats: int) -> ArrayMesh:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var dark := Color(0.14, 0.15, 0.17)
	if kind == "gondola":
		var wide := clampf(1.7 + seats * 0.045, 2.0, 2.8)
		_box(st, Vector3(0.0, -1.0, 0.0), Vector3(0.12, 2.0, 0.12), dark)
		_box(st, Vector3(0.0, -2.05, 0.0), Vector3(wide * 0.9, 0.14, wide * 0.9), Color(0.85, 0.86, 0.86))
		_box(st, Vector3(0.0, -2.75, 0.0), Vector3(wide * 0.97, 1.3, wide * 0.97), Color(0.10, 0.16, 0.20))
		_box(st, Vector3(0.0, -3.85, 0.0), Vector3(wide, 0.95, wide), Color(0.74, 0.13, 0.10))
	else:
		var wide := clampf(seats * 0.52, 1.1, 3.1)
		_box(st, Vector3(0.0, -1.2, 0.0), Vector3(0.09, 2.4, 0.09), dark)
		_box(st, Vector3(0.0, -2.4, 0.0), Vector3(wide, 0.08, 0.08), dark)
		_box(st, Vector3(0.0, -2.85, 0.24), Vector3(wide, 0.85, 0.08), Color(0.13, 0.22, 0.36))
		_box(st, Vector3(0.0, -3.25, -0.03), Vector3(wide, 0.10, 0.55), Color(0.13, 0.22, 0.36))
	return st.commit()

static func _box(st: SurfaceTool, c: Vector3, size: Vector3, col: Color) -> void:
	var h := size * 0.5
	for axis in range(3):
		for s in [-1.0, 1.0]:
			var n := Vector3.ZERO
			n[axis] = s
			var u := Vector3.ZERO
			u[(axis + 1) % 3] = h[(axis + 1) % 3]
			var v := Vector3.ZERO
			v[(axis + 2) % 3] = h[(axis + 2) % 3] * s
			var m := c + n * h
			for p: Vector3 in [m - u - v, m + u + v, m + u - v, m - u - v, m - u + v, m + u + v]:
				st.set_normal(n)
				st.set_color(col.srgb_to_linear())
				st.add_vertex(p)

# --- movement ----------------------------------------------------------------------------------------------------

func update(elapsed: float, player: Vector3) -> void:
	_frame += 1
	var p := Vector2(player.x, player.z)
	for i in range(lifts.size()):
		var lift := lifts[i]
		var area: Rect2 = lift["area"]
		var d := p.distance_to(p.clamp(area.position, area.end))
		(lift["cabins"] as Node3D).visible = d < CABIN_VIEW
		if d < SMOOTH_VIEW or (d < CABIN_VIEW and (_frame + i) % 6 == 0):
			_move_cabins(lift, elapsed)

func _move_cabins(lift: Dictionary, elapsed: float) -> void:
	var mm: MultiMesh = (lift["cabins"] as MultiMeshInstance3D).multimesh
	var path: PackedVector3Array = lift["path"]
	var origin: Vector3 = lift["origin"]
	var length: float = lift["length"]
	var off: float = lift["off"]
	var n := mm.instance_count
	var buf := PackedFloat32Array()
	buf.resize(n * 12)
	for k in range(n):
		var d := fposmod(2.0 * length * k / n + elapsed * float(lift["speed"]), 2.0 * length)
		var up := d < length
		var at := (d if up else 2.0 * length - d) / STEP
		var i := mini(int(at), path.size() - 2)
		var a := path[i]
		var b := path[i + 1]
		var side := _side(a, b)
		var p := a.lerp(b, at - i) - origin + side * (off if up else -off)
		var fwd := Vector3(b.x - a.x, 0.0, b.z - a.z).normalized() * (1.0 if up else -1.0)
		# Columns: right, up, back
		var right := fwd.cross(Vector3.UP)
		var o := k * 12
		buf[o] = right.x
		buf[o + 2] = -fwd.x
		buf[o + 3] = p.x
		buf[o + 5] = 1.0
		buf[o + 7] = p.y
		buf[o + 8] = right.z
		buf[o + 10] = -fwd.z
		buf[o + 11] = p.z
	mm.buffer = buf
