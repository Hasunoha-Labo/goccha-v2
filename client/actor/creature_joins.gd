extends RefCounted
## When and where one motion of a creature runs into the next (#140). The world starts, stops and
## turns a body within a tick; the drawn one gathers itself before it sets off, runs on a little as
## it stops, and turns there. Display only: the world never hears of it, and nothing of it is left
## by the time a windup is drawn to its hold, so every blow is shown where and when the world has it.
##
## Each course is a closed form in the seconds since its motion began, so a pause, a slowed world
## and any frame rate show the same. The motions of a blow (BLOW) pass into each other as they are;
## only one taken up again after a hit is joined to that hit (creature_figure.gd _join).
## How a body is posed for it is creature_weight.gd's; the numbers of each kind are in its row.

const BLOW: Array[String] = ["windup", "strike", "recover"]
const TICK := 1.0 / 64.0
## A body that has stood, or gone, for so long shows its next start or stop in full [s].
const FULL := 0.25
## It gathers itself where it stands until the first, and has caught up with the world by the second
## [s]; meanwhile it is never drawn further behind than the third [m].
const HOLD := 0.136
const CAUGHT := 0.612
const FURTHEST := 0.23
## How long the weight goes to and fro as it sets off and as it comes to a stand [s].
const SETS_OFF := 0.782
const SETTLES := 0.5
## What is left of the last course is gone by then in a walk and in anything else, before a blow
## that fells the body has rolled it off its feet [s].
const WALKED_OFF := 0.25
const SETTLED := 0.15
## A body that stops is at its furthest beyond its place after the first, and back by the last [s].
const RUNS_ON := 0.08
const COMES_BACK := 0.3
const IS_BACK := 0.6
## A walk's pace is taken over this long: a frame may show one step of the world or two [s].
const PACE_OVER := 0.06
## A walk/run blend follows speed averaged over this long so sudden speed shifts stay smooth [s].
const RUN_PACE_OVER := 0.24
## How long a pose passes into the next motion: into a stand or what a hit left of a recovery, into a
## windup, and into a blow taken or a fall [s]. Into a walk it does so between these two, once the body has gathered itself.
const INTO_STAND := 0.2
const INTO_WINDUP := 0.22
const INTO_BLOW := 0.15
const INTO_WALK := Vector2(0.085, 0.34)

## How heavily the body starts, stops and settles (1.0 default; >1 heavier, <1 lighter).
var inertia := 1.0
## How far the body is drawn from its place while it sets off [m].
var behind := Vector3.ZERO
## The pace the body last walked at [m/s], and the smoother pace that drives walk/run blends.
var velocity := Vector3.ZERO
var run_speed := 0.0
var _going := false
var _began := -INF
var _began_at := Vector3.ZERO
## How far into its motion a body is that the world stopped a tick before it told so [s].
var _early := 0.0
var _fully := 0.0
var _kept_up := 0.0
var _left := Vector2.ZERO
var _glide := Vector3.ZERO
## Where the world had a walking body, and when: [seconds, place], oldest first.
var _steps: Array[Array] = []


## Seconds into the motion shown. A blow, taken or given, and a fall run on their own time, which
## stands still in a hitstop.
func into(phase: String, seconds: float, clock: float) -> float:
	return maxf(clock - _began if phase in ["idle", "move"] else seconds, 0.0) + _early


## The body is at `point` now. Told before anything else is asked of a frame that walks.
func walk_to(point: Vector3, clock: float) -> void:
	if not _steps.is_empty() and _steps[-1][1] != point:
		_steps.append([clock, point])
		while _steps.size() > 2 and clock - float(_steps[1][0]) >= RUN_PACE_OVER:
			_steps.pop_front()
		var short_idx := 0
		while short_idx + 2 < _steps.size() and clock - float(_steps[short_idx + 1][0]) >= PACE_OVER:
			short_idx += 1
		var over: float = clock - float(_steps[short_idx][0])
		velocity = (point - (_steps[short_idx][1] as Vector3)) / maxf(over, TICK)
		velocity.y = 0.0
		var long_over: float = clock - float(_steps[0][0])
		var avg := (point - (_steps[0][1] as Vector3)) / maxf(long_over, TICK)
		avg.y = 0.0
		run_speed = avg.length()
	var gone := (_began_at - point) * _fully if _going else Vector3.ZERO
	gone.y = 0.0
	behind = gone.limit_length(FURTHEST * _fully) * (1.0 - smoothstep(HOLD * inertia, CAUGHT * inertia, clock - _began))


## Notes that `phase` took over at the clock `at`, the body last seen at `from`, with `left` of the
## weight still on its way (weight). `was` is the phase before it, "" for a body not seen before.
func begin(phase: String, was: String, left: Vector2, at: float, from: Vector3) -> void:
	_left = left
	var goes := phase == "move"
	_fully = clampf(_kept_up / FULL, 0.0, 1.0) if goes != _going and not phase in ["hurt", "fallen"] else 0.0
	if goes != _going:
		_kept_up = 0.0
	_glide = velocity if was == "move" and phase in ["idle", "windup"] else Vector3.ZERO
	_early = TICK if was == "move" else 0.0
	_going = goes
	_began = at
	_began_at = from
	if not (goes and was == "move"):
		_steps.clear()
		if goes:
			_steps.append([at, from])
			velocity = Vector3.ZERO
			run_speed = 0.0
	behind = Vector3.ZERO


func pass_time(elapsed: float) -> void:
	_kept_up += elapsed


## Whether the walk shown begins from a full stand.
func from_a_stand() -> bool:
	return _going and _fully >= 1.0


func is_setting_off(clock: float) -> bool:
	return _going and _fully > 0.0 and clock - _began < CAUGHT * inertia


## How much of its full travel speed a setting-off body has reached by `clock` (0..1).
func pace_share(clock: float) -> float:
	return smoothstep(HOLD * inertia, CAUGHT * inertia, clock - _began) if is_setting_off(clock) else 1.0


## The pace at which the world has had a body go that still sets off, which is at `point` for it by now [m/s].
func sets_off_at(point: Vector3, clock: float) -> Vector3:
	var gone := point - _began_at
	return Vector3(gone.x, 0.0, gone.z) / (clock - _began + TICK) if is_setting_off(clock) else Vector3.ZERO


## Where the weight is `t` into a motion: x from -1, drawn back, to 1, thrown forward; y how far it
## has sunk, 1 at the most. In a windup it is back by `drawn` 1, how far that is drawn to its hold.
func weight(phase: String, drawn: float, t: float) -> Vector2:
	if phase in ["strike", "recover"]:
		return Vector2.ZERO
	var scaled := t / inertia
	var course := (setting_off(scaled) if _going else coming_to_stand(scaled)) * _fully
	course += _left * (1.0 - clampf(scaled / (WALKED_OFF if _going else SETTLED), 0.0, 1.0)) ** 3
	return course * (1.0 - smoothstep(0.4, 1.0, drawn))


static func setting_off(t: float) -> Vector2:
	var back := smoothstep(0.0, 0.119, t) * (1.0 - smoothstep(HOLD, 0.289, t))
	var drive := smoothstep(HOLD, 0.323, t) * (1.0 - smoothstep(0.34, SETS_OFF, t))
	return Vector2(1.25 * drive - back, back - 0.25 * drive)


static func coming_to_stand(t: float) -> Vector2:
	var shown := smoothstep(0.0, 0.09, t) * (1.0 - smoothstep(0.3, SETTLES, t))
	return Vector2(1.8 * sin(15.0 * t), 1.1 * sin(12.0 * t)) * exp(-8.0 * t) * shown


## How far a body that walked until now still runs on over its feet [m].
func glide(drawn: float, t: float) -> Vector3:
	var left := (1.0 - smoothstep(COMES_BACK * inertia, IS_BACK * inertia, t)) * (1.0 - smoothstep(0.4, 1.0, drawn))
	return _glide * t * exp(-t / (RUNS_ON * inertia)) * left


## How long the pose of the last motion passes into `phase`, a windup being `hold` long to its hold.
static func passing(phase: String, hold: float) -> float:
	match phase:
		"windup":
			return minf(INTO_WINDUP, hold)
		"hurt", "fallen":
			return INTO_BLOW
	return INTO_STAND


## How far the new motion has taken over, `t` into it.
static func taken(phase: String, length: float, t: float) -> float:
	return smoothstep(INTO_WALK.x, INTO_WALK.y, t) if phase == "move" else smoothstep(0.0, length, t)
