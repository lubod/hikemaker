class_name PlaceLabels
extends Control
# Names of the summits, huts, tarns and other places written over the landscape, only for places the hiker can see

const SYMBOL := {"peak": "▲", "pass": "◡", "hut": "⌂", "water": "≈", "start": "★", "sight": "◆", "cave": "∩"}
const COLOR := {
	"peak": Color(1.0, 0.93, 0.74), "pass": Color(0.90, 0.86, 0.76), "hut": Color(1.0, 0.74, 0.46), "water": Color(0.62, 0.86, 1.0),
	"start": Color(0.72, 0.94, 0.66), "sight": Color(0.94, 0.80, 1.0)
}
const REACH := {"peak": 24000.0, "pass": 5000.0, "hut": 7000.0, "water": 4500.0, "start": 4500.0, "sight": 4000.0} # metres
const WEIGHT := {"peak": 1.0, "pass": 0.35, "hut": 0.9, "water": 0.5, "start": 0.4, "sight": 0.5}
const LIFT := {"peak": 3.0, "hut": 9.0} # metres above the ground
# The places of the hand-made valley come without a category
const VALLEY := {
	"lake": "water", "waterfall": "water", "azure_tarn": "water", "hotsprings": "water", "summit": "peak", "sunridge": "peak", "crag": "peak",
	"highland_pass": "pass", "crystal_grotto": "cave", "echo_tunnel": "cave", "frostfang_ice": "cave"
}
const NEAREST := 30.0
const MAX_LABELS := 26
const ROWS := 5 # how many times a label may move up to make room
const TOP := 110.0 # below the top bar and the compass
const SIGHT_USEC := 900 # per frame, for finding out what the terrain hides

const PALE := Color(0.90, 0.90, 0.86)

var shown := 0 # labels in the last picture
var _terrain: TerrainSystem
var _places: Array[Dictionary] = []
var _near: Array[Dictionary] = [] # within reach, the most important first
var _screen: Array[Dictionary] = [] # of them the ones in the picture
var _near_from := Vector3.INF
var _turn := 0
var _plate := StyleBoxFlat.new()

func _init() -> void:
	_plate.bg_color = Color(0.05, 0.08, 0.09)
	_plate.set_corner_radius_all(5)
	set_anchors_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_IGNORE

func setup(terrain: TerrainSystem) -> void:
	_terrain = terrain
	_places.clear()
	for lm in terrain.landmarks:
		var cat := String(lm.get("category", VALLEY.get(lm["id"], "sight")))
		var pos: Vector3 = lm["pos"]
		_places.append({
			"name": String(lm["name"]), "cat": cat if REACH.has(cat) else "sight", "at": pos + Vector3.UP * float(LIFT.get(cat, 4.0)),
			"asl": float(lm.get("ele", pos.y + terrain.elevation_offset_m)), "symbol": SYMBOL.get(cat, "◆"), "sees": false, "alpha": 0.0
		})
	_near_from = Vector3.INF

func update(dt: float, camera: Camera3D, covered: bool) -> void:
	if not visible or _terrain == null:
		return
	_screen.clear()
	if not covered:
		var eye := camera.global_position
		if eye.distance_to(_near_from) > 40.0:
			_find_near(eye)
		var frame := Rect2(Vector2.ZERO, size).grow(30.0)
		for p in _near:
			if camera.is_position_behind(p["at"]):
				continue
			var at := camera.unproject_position(p["at"])
			if frame.has_point(at):
				p["at2"] = at
				_screen.append(p)
		_look(eye)
	for p in _near:
		p["alpha"] = move_toward(p["alpha"], 1.0 if p["sees"] else 0.0, dt * 4.0)
	queue_redraw()

func _find_near(eye: Vector3) -> void:
	_near_from = eye
	var before := _near
	_near = []
	for p in _places:
		var d := eye.distance_to(p["at"])
		if d < NEAREST or d > REACH[p["cat"]]:
			continue
		p["dist"] = d
		# A high summit far away is worth as much as a small hill nearby
		var high := clampf((float(p["asl"]) - 900.0) / 700.0, 0.4, 3.0) if p["cat"] == "peak" else 1.0
		p["score"] = WEIGHT[p["cat"]] * high * high / (d + 600.0)
		_near.append(p)
	_near.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return a["score"] > b["score"])
	for p in before:
		if not _near.has(p):
			p["sees"] = false
			p["alpha"] = 0.0

# Looks again at a few places in every frame, one after another
func _look(eye: Vector3) -> void:
	var start := Time.get_ticks_usec()
	for i in range(_screen.size()):
		_turn = (_turn + 1) % _screen.size()
		var p := _screen[_turn]
		p["sees"] = sees(eye, p["at"])
		if Time.get_ticks_usec() - start > SIGHT_USEC:
			return

# Whether no terrain stands between two points
func sees(from: Vector3, to: Vector3) -> bool:
	var dist := Vector2(from.x, from.z).distance_to(Vector2(to.x, to.z))
	var end := dist - maxf(25.0, dist * 0.008) # the top itself does not hide the place
	var d := 8.0
	while d < end:
		var p := from.lerp(to, d / dist)
		if _terrain.get_terrain_height(p.x, p.z) > p.y + 0.5:
			return false
		d += clampf(d * 0.05, 6.0, 60.0)
	return true

func _draw() -> void:
	var font := get_theme_default_font()
	var labels := []
	var taken: Array[Rect2] = []
	for p in _screen:
		var alpha: float = p["alpha"]
		if alpha <= 0.02 or labels.size() >= MAX_LABELS:
			continue
		var near := clampf(1.0 - float(p["dist"]) / 15000.0, 0.0, 1.0)
		var fs := roundi(lerpf(12.0, 15.0, near))
		var name := "%s %s" % [p["symbol"], p["name"]]
		var info := HikeInstruments.distance(p["dist"])
		if p["cat"] in ["peak", "pass", "hut"]:
			info = "%s m · %s" % [HikeInstruments.number(p["asl"]), info]
		var w1 := font.get_string_size(name, HORIZONTAL_ALIGNMENT_LEFT, -1, fs).x
		var w2 := font.get_string_size(info, HORIZONTAL_ALIGNMENT_LEFT, -1, 11).x
		var w := maxf(w1, w2) + 12.0
		var h := fs + 19.0
		var at: Vector2 = p["at2"]
		var rect := Rect2(clampf(at.x - w * 0.5, 4.0, size.x - w - 4.0), at.y - h - 14.0, w, h)
		var free := false
		for row in range(ROWS):
			free = rect.position.y >= TOP and not taken.any(func(r: Rect2) -> bool: return r.intersects(rect))
			if free:
				break
			rect.position.y -= h + 2.0
		if not free:
			continue
		taken.append(rect)
		var col := Color(COLOR[p["cat"]], alpha * lerpf(0.85, 1.0, near))
		labels.append([rect, at, col, name, w1, fs, info, w2])
	shown = labels.size()
	# All lines first, so that none crosses a name
	for l in labels:
		var foot := Vector2(l[1].x, l[0].end.y)
		draw_line(foot, l[1], Color(0.03, 0.05, 0.06, l[2].a * 0.6), 3.0, true)
		draw_line(foot, l[1], Color(l[2], l[2].a * 0.8), 1.2, true)
	for l in labels:
		var rect: Rect2 = l[0]
		var col: Color = l[2]
		_plate.bg_color.a = col.a * 0.62
		draw_style_box(_plate, rect)
		draw_string(font, rect.position + Vector2((rect.size.x - l[4]) * 0.5, l[5] + 1.0), l[3], HORIZONTAL_ALIGNMENT_LEFT, -1, l[5], col)
		draw_string(font, rect.position + Vector2((rect.size.x - l[7]) * 0.5, l[5] + 14.0), l[6], HORIZONTAL_ALIGNMENT_LEFT, -1, 11, Color(PALE, col.a))
