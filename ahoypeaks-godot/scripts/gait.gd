class_name Gait
extends RefCounted
# The steps of the hiker: how long they are at a given speed and which foot stands when.
# One cycle is two steps; the left foot comes down at phase 0, the right one at 0.5.
# The phase follows the walked distance and not the clock, so the feet do not slide.

const RUN_FROM := 2.1 # m/s, where people begin to run
const RUN_FULL := 2.9
const IDLE := 0.12 # m/s, slower is standing

var phase := 0.0
var speed := 0.0 # m/s
var run := 0.0 # 0 walking, 1 running
var weight := 0.0 # 0 standing, 1 in full stride
var stepping := false
var feet_home := true # set by the avatar: both feet stand below the body
var steep := 0.0
var length := 1.3 # metres of the present cycle
var stance := 0.62 # share of the cycle a foot stands

func reset() -> void:
	speed = 0.0
	run = 0.0
	weight = 0.0
	steep = 0.0
	stepping = false
	feet_home = true

# Measured on people: longer and faster steps with the speed. Faster than a sprinter the steps get only longer.
static func cycle_length(v: float, running: float) -> float:
	return lerpf(1.28 * pow(maxf(v, 0.25), 0.42), maxf(1.3, v / (1.15 + 0.08 * v)), running)

static func stance_share(v: float, running: float) -> float:
	return lerpf(clampf(0.675 - 0.04 * v, 0.58, 0.67), clampf(minf(0.88, 0.52 + 0.08 * v) / cycle_length(v, 1.0), 0.10, 0.42), running)

# moved: metres since the last call, grade: how steep it goes up or down (1 is 45 degrees), which makes the steps
# shorter. Returns how many times a foot came down.
func advance(dt: float, moved: float, grade: float = 0.0) -> int:
	if dt <= 0.0:
		return 0
	var now := moved / dt
	speed = lerpf(speed, now, 1.0 - exp(-dt * 10.0))
	run = move_toward(run, smoothstep(RUN_FROM, RUN_FULL, speed), dt * 4.0)
	steep = lerpf(steep, minf(absf(grade), 1.2), 1.0 - exp(-dt * 6.0))
	length = cycle_length(speed, run) / (1.0 + 1.1 * steep * (1.0 - 0.6 * run))
	stance = stance_share(speed, run)
	var going := now > IDLE
	if going and not stepping:
		stepping = true
		phase = stance - 0.5 # the right foot leaves the ground first
	elif stepping and not going and speed < IDLE and feet_home:
		stepping = false
	weight = move_toward(weight, 1.0 if going else 0.0, dt * 5.0)
	if not stepping:
		return 0
	# Who walks slowly or stops still brings the foot down in time
	var before := phase
	phase += maxf(moved / length, dt * (0.85 if speed < 0.6 else 0.0))
	return floori(phase * 2.0) - floori(before * 2.0)
