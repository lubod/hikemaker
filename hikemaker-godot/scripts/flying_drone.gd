class_name FlyingDrone
extends RefCounted
# The drone the hiker sends up: it flies freely over the whole map while the hiker waits below.
# It keeps above the ground and the water by itself and starts to climb in time before a slope.

const SPEEDS: Array[float] = [5.0, 10.0, 20.0, 40.0, 80.0, 160.0, 320.0] # m/s, set with the wheel
const FAST := 2.5 # with Shift
const VERTICAL := 0.6 # share of the speed for flying up and down
const CLEARANCE := 2.5 # metres above the ground and the water
const ROOFS := 14.0 # metres above the ground, higher there is nothing to fly into
const DODGE := 30.0 # m/s, a faster drone does not go round trees and houses
const CEILING := 800.0 # metres above the highest place of the map
const MAX_CLIMB := 45.0 # m/s; a wall that would need more slows the flight down
const MAX_CLIMB_SHARE := 0.5 # of the chosen speed, for the fast ones
const AHEAD := [0.3, 2.2] # seconds from .. to, where the slope in front is measured, at least every 60 m

var active := false
var pos := Vector3.ZERO
var vel := Vector3.ZERO
var pitch := 0.0
var roll := 0.0
var gear := 3
var climb_limit := MAX_CLIMB

var _terrain: TerrainSystem
var _buildings: BuildingSystem
var _nature: NatureSystem
var _limit := Vector2.ZERO
var _ceiling := 0.0

func start(terrain: TerrainSystem, buildings: BuildingSystem, nature: NatureSystem, limit: Vector2, from: Vector3) -> void:
	_terrain = terrain
	_buildings = buildings
	_nature = nature
	_limit = limit
	_ceiling = from.y
	for lm in terrain.landmarks:
		_ceiling = maxf(_ceiling, (lm["pos"] as Vector3).y)
	_ceiling += CEILING
	pos = Vector3(clampf(from.x, -limit.x, limit.x), maxf(from.y, lowest(from.x, from.z)), clampf(from.z, -limit.y, limit.y))
	vel = Vector3.ZERO
	pitch = -0.18
	roll = 0.0
	active = true

func change_speed(steps: int) -> void:
	gear = clampi(gear + steps, 0, SPEEDS.size() - 1)

# The lowest height the drone may have there
func lowest(x: float, z: float) -> float:
	var y := _terrain.get_terrain_height(x, z)
	if _terrain.is_water_at(x, z):
		y = maxf(y, _terrain.get_water_surface_y(x, z))
	return y + CLEARANCE

func above_ground() -> float:
	return pos.y - _terrain.get_terrain_height(pos.x, pos.z)

# wish: where to, in the directions of the world, every part from -1 to 1
func step(dt: float, wish: Vector3, fast: bool, yaw: float) -> void:
	var top := SPEEDS[gear] * (FAST if fast else 1.0)
	var flat := Vector2(wish.x, wish.z).limit_length(1.0) * top
	var target := Vector3(flat.x, clampf(wish.y, -1.0, 1.0) * top * VERTICAL, flat.y)
	vel = vel.lerp(target, 1.0 - exp(-dt * (3.2 if target == Vector3.ZERO else 2.2)))

	var climb := -INF
	var samples := clampi(ceili(vel.length() * AHEAD[1] / 60.0), 5, 30)
	for i in range(samples):
		var t := lerpf(AHEAD[0], AHEAD[1], pow(float(i) / (samples - 1), 1.3))
		var x := clampf(pos.x + vel.x * t, -_limit.x, _limit.x)
		var z := clampf(pos.z + vel.z * t, -_limit.y, _limit.y)
		climb = maxf(climb, (lowest(x, z) - pos.y) / t)
	climb_limit = maxf(MAX_CLIMB, top * MAX_CLIMB_SHARE)
	if climb > climb_limit:
		vel.x *= climb_limit / climb
		vel.z *= climb_limit / climb
	vel.y = maxf(vel.y, minf(climb, climb_limit))

	var next := pos + vel * dt
	if vel.length() < DODGE and above_ground() < ROOFS:
		var p2 := Vector2(next.x, next.z)
		if _buildings != null:
			p2 = _buildings.resolve_player_movement(p2, next.y - 0.6, 0.7)["pos"]
		if _nature != null:
			p2 = _nature.resolve_player_movement(p2, next.y - 0.6, 0.7)["pos"]
		next.x = p2.x
		next.z = p2.y
	pos.x = clampf(next.x, -_limit.x, _limit.x)
	pos.z = clampf(next.z, -_limit.y, _limit.y)
	pos.y = clampf(next.y, lowest(pos.x, pos.z), maxf(_ceiling, lowest(pos.x, pos.z)))
	if absf(pos.x) >= _limit.x:
		vel.x = 0.0
	if absf(pos.z) >= _limit.y:
		vel.z = 0.0
	if pos.y >= _ceiling:
		vel.y = minf(vel.y, 0.0)

	# Leans into a sideways flight
	var side := vel.dot(Vector3(cos(yaw), 0.0, -sin(yaw))) / top
	roll = lerpf(roll, clampf(side, -1.0, 1.0) * 0.07, minf(1.0, dt * 4.0))
