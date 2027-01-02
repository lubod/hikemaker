class_name HikeInstruments
extends Control
# The hiker's instruments: a compass strip at the top, and altitude, speed, slope and the walked distance at the left

const COMPASS_W := 430.0
const COMPASS_SPAN := 130.0 # degrees shown on the strip
const PANEL := Vector2(218.0, 138.0)
const POINTS := ["N", "NE", "E", "SE", "S", "SW", "W", "NW"]
const JUMP_M := 25.0 # a longer step within one frame is a move to another place, not walking
const TOP_SPEED := 25.0 # m/s; nobody moves faster on foot, so that was a push or a short jump on the map

const GOLD := Color(0.96, 0.84, 0.48)
const PALE := Color(0.93, 0.92, 0.87)
const DIM := Color(0.72, 0.70, 0.63)

var heading := 0.0 # degrees from the north, where the camera looks
var target_bearing := -1.0 # towards the chosen destination, negative without one
var altitude := 0.0
var speed_kmh := 0.0
var slope_deg := 0.0
var grade_pct := 0.0 # up (+) or down (-) in the direction of the view
var walked_m := 0.0
var climbed_m := 0.0
var descended_m := 0.0

var _terrain: TerrainSystem
var _box := StyleBoxFlat.new()
var _last := Vector3.INF
var _level := 0.0 # altitude from which the next climb or descent is counted
var _slope_in := 0.0
var _drawn := []
var _flight: FlyingDrone # the instruments of the drone are shown while it flies

func _init() -> void:
	set_anchors_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	_box.bg_color = Color(0.06, 0.06, 0.05, 0.66)
	_box.border_color = Color(0.84, 0.74, 0.54, 0.28)
	_box.set_border_width_all(1)
	_box.set_corner_radius_all(10)

func setup(terrain: TerrainSystem) -> void:
	_terrain = terrain

# Every frame, also while hidden, so that the distance is complete
func track(dt: float, feet: Vector3, camera: Camera3D, target: Variant, flight: FlyingDrone = null, in_air: bool = false) -> void:
	if _terrain == null or dt <= 0.0:
		return
	_flight = flight
	altitude = feet.y + _terrain.elevation_offset_m
	var step := feet.distance_to(_last) if _last != Vector3.INF else INF
	var flat := Vector2(feet.x - _last.x, feet.z - _last.z).length()
	var up := 0.0 if in_air else absf(feet.y - _last.y) # slopes and ladders count, a jump or a fall does not
	_last = feet
	if step < JUMP_M:
		if flat <= TOP_SPEED * dt:
			# Stepping up on a boulder takes one frame, that is not a speed either
			var v := Vector2(flat / dt, minf(up / dt, maxf(4.5, flat / dt * 1.5))).length()
			speed_kmh = lerpf(speed_kmh, v * 3.6, minf(1.0, dt * 4.0))
			walked_m += Vector2(flat, up).length()
		# Small bumps do not count as climbing
		var rise := altitude - _level
		if absf(rise) >= 2.0:
			climbed_m += maxf(rise, 0.0)
			descended_m += maxf(-rise, 0.0)
			_level = altitude
	else:
		speed_kmh = 0.0
		_level = altitude

	var view := -camera.global_basis.z
	if absf(view.y) > 0.95:
		view = camera.global_basis.y * -signf(view.y)
	var dir := Vector2(view.x, view.z).normalized()
	heading = fposmod(rad_to_deg(atan2(dir.x, -dir.y)), 360.0)
	target_bearing = -1.0
	if target is Vector2:
		var from := flight.pos if flight != null else feet
		target_bearing = fposmod(rad_to_deg(atan2(target.x - from.x, from.z - target.y)), 360.0)
	if flight != null:
		if is_visible_in_tree():
			_drawn = []
			queue_redraw()
		return
	_slope_in -= dt
	if _slope_in <= 0.0:
		_slope_in = 0.2
		slope_deg = _terrain.get_terrain_slope_deg(feet.x, feet.z)
		var ahead := _terrain.get_terrain_height(feet.x + dir.x * 4.0, feet.z + dir.y * 4.0)
		var behind := _terrain.get_terrain_height(feet.x - dir.x * 4.0, feet.z - dir.y * 4.0)
		grade_pct = (ahead - behind) / 8.0 * 100.0
	if is_visible_in_tree():
		var now := [snappedf(heading, 0.2), snappedf(target_bearing, 0.5), roundi(altitude), snappedf(speed_kmh, 0.1), roundi(slope_deg), roundi(grade_pct), roundi(walked_m / 10.0), roundi(climbed_m), roundi(descended_m), size]
		if now != _drawn:
			_drawn = now
			queue_redraw()

# The next place is not reached on foot
func forget_place() -> void:
	_last = Vector3.INF

static func point_name(deg: float) -> String:
	return POINTS[roundi(deg / 45.0) % 8]

# 12345.6 -> "12 345,6"
static func number(value: float, decimals: int = 0) -> String:
	var text := String.num(absf(value), decimals).pad_decimals(decimals)
	var whole := text.get_slice(".", 0)
	for at in range(whole.length() - 3, 0, -3):
		whole = whole.insert(at, "\u00a0")
	var sign := "−" if value < 0.0 and text.to_float() > 0.0 else ""
	return sign + whole + ("," + text.get_slice(".", 1) if decimals > 0 else "")

static func distance(m: float) -> String:
	return "%s m" % number(m) if m < 1000.0 else "%s km" % number(m / 1000.0, 1 if m >= 10000.0 else 2)

func _draw() -> void:
	_draw_compass(Vector2(size.x * 0.5, 60.0))
	_draw_panel(Vector2(14.0, size.y - 74.0 - PANEL.y))

func _draw_compass(top: Vector2) -> void:
	var font := get_theme_default_font()
	var w := minf(COMPASS_W, size.x - 28.0)
	draw_style_box(_box, Rect2(top.x - w * 0.5, top.y, w, 44.0))
	var per_deg := (w - 24.0) / COMPASS_SPAN
	var first := ceili((heading - COMPASS_SPAN * 0.5) / 5.0) * 5
	for deg in range(first, floori(heading + COMPASS_SPAN * 0.5) + 1, 5):
		var x := top.x + (deg - heading) * per_deg
		var fade := 1.0 - 0.75 * absf(deg - heading) / (COMPASS_SPAN * 0.5)
		if deg % 45 == 0:
			var name := point_name(fposmod(deg, 360.0))
			var main := name.length() == 1
			var fs := 16 if main else 13
			var tw := font.get_string_size(name, HORIZONTAL_ALIGNMENT_LEFT, -1, fs).x
			draw_string(font, Vector2(x - tw * 0.5, top.y + 37.0), name, HORIZONTAL_ALIGNMENT_LEFT, -1, fs, Color(1.0, 0.45, 0.36, fade) if name == "N" else Color(GOLD if main else PALE, fade))
			draw_line(Vector2(x, top.y + 17.0), Vector2(x, top.y + 23.0), Color(PALE, fade), 1.5)
		else:
			draw_line(Vector2(x, top.y + 17.0), Vector2(x, top.y + (22.0 if deg % 15 == 0 else 20.0)), Color(DIM, fade * 0.8), 1.0)
	if target_bearing >= 0.0:
		var off := clampf(wrapf(target_bearing - heading, -180.0, 180.0), -COMPASS_SPAN * 0.5, COMPASS_SPAN * 0.5) * per_deg
		draw_colored_polygon(PackedVector2Array([Vector2(top.x + off - 6.0, top.y + 44.0), Vector2(top.x + off + 6.0, top.y + 44.0), Vector2(top.x + off, top.y + 35.0)]), Color(1.0, 0.76, 0.20))
	var text := "%s %d°" % [point_name(heading), roundi(heading) % 360]
	var tw := font.get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1, 12).x
	draw_string(font, Vector2(top.x - tw * 0.5, top.y + 13.0), text, HORIZONTAL_ALIGNMENT_LEFT, -1, 12, PALE)
	draw_line(Vector2(top.x, top.y + 16.0), Vector2(top.x, top.y + 25.0), GOLD, 2.0)

func _draw_panel(at: Vector2) -> void:
	draw_style_box(_box, Rect2(at, PANEL))
	var steep := Color(0.60, 0.88, 0.54) if slope_deg < 15.0 else (GOLD if slope_deg < 30.0 else (Color(1.0, 0.66, 0.30) if slope_deg < 45.0 else Color(1.0, 0.45, 0.36)))
	var up := grade_pct >= 0.0
	var rows := [
		["Výška", "%s m n. m." % number(altitude), GOLD],
		["Rýchlosť", "%s km/h" % number(speed_kmh if speed_kmh >= 0.1 else 0.0, 1), PALE],
		["Sklon svahu", "%d°" % roundi(slope_deg), steep],
		["Pred tebou", "%s %s %%" % ["▲" if up else "▼", number(absf(grade_pct))], PALE],
		["Prejdené", distance(walked_m), PALE],
		["Prevýšenie", "↑ %s  ↓ %s m" % [number(climbed_m), number(descended_m)], PALE]
	] if _flight == null else [
		["Výška", "%s m n. m." % number(_flight.pos.y + _terrain.elevation_offset_m), GOLD],
		["Nad zemou", "%s m" % number(_flight.above_ground()), PALE],
		["Rýchlosť", "%s km/h" % number(_flight.vel.length() * 3.6), PALE],
		["Stúpanie", "%s m/s" % number(_flight.vel.y, 1), PALE],
		["Od turistu", distance(_last.distance_to(_flight.pos)), PALE],
		["Rýchlosť letu", "%d / %d" % [_flight.gear + 1, FlyingDrone.SPEEDS.size()], DIM]
	]
	var font := get_theme_default_font()
	for i in range(rows.size()):
		var y := at.y + 23.0 + i * 20.5
		draw_string(font, Vector2(at.x + 12.0, y), rows[i][0], HORIZONTAL_ALIGNMENT_LEFT, -1, 12, DIM)
		draw_string(font, Vector2(at.x + 84.0, y), rows[i][1], HORIZONTAL_ALIGNMENT_RIGHT, PANEL.x - 96.0, 14, rows[i][2])
