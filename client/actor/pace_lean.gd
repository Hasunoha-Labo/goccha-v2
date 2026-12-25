extends RefCounted
## How the upper body goes with a change of speed (#136): it leans towards where the feet are
## being driven, forward setting out and back coming to rest, and swings upright once the speed
## holds. The world says how fast the body moves in each tick; a spring of two numbers makes the
## lean of it, one tick at a time, so a pause, a slowed world and any frame rate show the same.
## Display only. The figure takes `at` as its `lean` and adds it to the pose, below what it takes
## from a blow (struck_sway.gd).

const StruckSway := preload("res://actor/struck_sway.gd")

## How quickly it swings [rad/s], how soon that is spent, and how fast it is set going by a
## change of speed [rad/s for every m/s].
const OMEGA := 19.6
const ZETA := 0.6
const GAIN := 7.0
const STEPS := 4
## A blow of the body's own lands where the world has it: the lean is let go over so many ticks
## before, and comes back as slowly.
const LETS_GO := 8.0

## The most a tick changes the speed of a body that nothing stops [m/s]: what takes more away,
## a wall or a blow, is no doing of its own.
var _most: float
var _step: float
var _speed := Vector2.ZERO
var _lean := Vector2.ZERO
var _swing := Vector2.ZERO
var _share := 1.0
var _tick := -1
## What it came to in the newest tick and in the one before.
var _shown := Vector2.ZERO
var _before := Vector2.ZERO


func _init(acceleration: float, ticks_per_second: float) -> void:
	_most = acceleration / ticks_per_second
	_step = 1.0 / ticks_per_second / STEPS


## The body goes at `speed` [m/s] in `tick`. `row` is what it does in a fight, or empty, and
## `struck` what blows still do to it, or null: while they hold it still it leans no further.
func observe(tick: int, speed: Vector2, row: Dictionary, struck: StruckSway) -> void:
	if _tick < 0:
		_tick = tick
		_speed = speed
	if tick <= _tick:
		return
	var change := ((speed - _speed) / (tick - _tick)).limit_length(_most)
	_speed = speed
	while _tick < tick:
		_tick += 1
		_before = _shown
		if struck != null and struck.holds(_tick):
			continue
		_swing += change * GAIN
		for i in STEPS:
			_swing -= (_lean * (OMEGA * OMEGA) + _swing * (2.0 * ZETA * OMEGA)) * _step
			_lean += _swing * _step
		var lands: bool = row.get("phase") == "strike" \
				or row.get("phase") == "windup" and row.phase_end_tick - _tick < LETS_GO
		_share = move_toward(_share, 0.0 if lands else 1.0, 1.0 / LETS_GO)
		_shown = _lean * _share


## The lean at `clock` [ticks], in the last tick observed: which way across the ground, and how
## far [rad].
func at(clock: float) -> Vector3:
	var lean := _before.lerp(_shown, clampf(clock - _tick + 1.0, 0.0, 1.0))
	return Vector3(lean.x, 0.0, lean.y)
