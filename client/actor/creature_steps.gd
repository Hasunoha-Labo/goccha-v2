extends RefCounted
## How the feet of a two-legged body whose row has `rounds` (creature_bodies.gd) go with it as it turns:
## they hold the ground they stand on and step after it one foot at a time, so that the body never spins
## over them like a plate. The feet of a walk are lifted by its own clip, those of a body that stands by
## this. Display only: the world never hears of it.
## Many-legged bodies with `gait` step and turn by many_legs.gd instead.

## How long a foot is in the air as a standing body turns, half a step cycle at the quickest walk [s].
const SWING := 0.125
## How long the quickest walk has one on the ground [s].
const STANDS := 0.16
## A foot steps once it is so far askew, and once the body has come round, however little [rad].
const LETS := 0.1
## The furthest a leg is drawn askew: beyond it the foot is dragged along [rad].
const FURTHEST := 1.1
## The body turns no further over a step of a foot [rad], but for one that would have to go so much quicker.
const OVER_A_STEP := 0.55
const HURRIES := 1.4
## A foot of a body that stands does not step for less than this, it creeps there [rad].
const LEAST := 0.01
## How quickly a foot the walk has in the air comes round [s], and how high it is held on the ground
## and how high it is free of it [m].
const COMES_ROUND := 0.015
const HELD := 0.004
const FREE := 0.012
const LIFT := 0.05
## The world turns a body once a tick; one it has not turned for longer than this has come round [s].
const TICK := 1.0 / 64.0
const ROUND := 1.5 * TICK

## How far round the body's middle each foot stands from where the motion shown has it [rad], and
## how high it is lifted over that [m].
var skew: Array[float] = [0.0, 0.0]
var lifts: Array[float] = [0.0, 0.0]
var _up := -1
var _into := 0.0
var _from := 0.0
var _pace := 0.0
var _since := 0.0
## From halfway on, a lifted foot goes to one spot on the ground however the body turns on meanwhile, so
## that it does not slide as it comes down.
var _to := 0.0
var _haste := 1.0


## The body turned `by` in `seconds`. `high` is how high its clip has each foot
## over the ground [m], empty as it stands. As `release` (0..1) rises into a blow, a foot
## lifted clear of the ground unwinds toward 0 instead of leading the turn so a kicking
## limb lands where the world aims it.
func turn(by: float, seconds: float, high: Array[float] = [], release := 0.0) -> void:
	if seconds <= 0.0:
		return
	lifts = [0.0, 0.0]
	# A foot is put down as far ahead of the body as the body leaves it behind until its next step.
	_since += seconds
	if by != 0.0:
		_pace = by / maxf(_since, TICK)
		_since = 0.0
	elif _since > ROUND:
		_pace = 0.0
	var lead := clampf(0.5 * _pace * (SWING if high.is_empty() else STANDS), -0.5 * FURTHEST, 0.5 * FURTHEST)
	if _up < 0:
		# Half a step more, for the body goes on over the spot it steps to.
		lead = clampf(2.0 * lead, -0.5 * FURTHEST, 0.5 * FURTHEST)
	if _pace == 0.0:
		for foot in 2:
			if foot != _up and absf(skew[foot]) < LEAST:
				skew[foot] = move_toward(skew[foot], 0.0, 0.25 * seconds)
	var air_goal := lead * (1.0 - release)
	# A walk that has only begun lifts none yet.
	if _up < 0 and not high.is_empty() and maxf(high[0], high[1]) > HELD:
		for foot in 2:
			skew[foot] = lerpf(skew[foot], air_goal, smoothstep(HELD, FREE, high[foot]) * (1.0 - exp(-seconds / COMES_ROUND)))
		_leave_behind(by, high, release)
		return
	if release > 0.0 and not high.is_empty():
		for foot in 2:
			if foot != _up and high[foot] > HELD:
				skew[foot] = lerpf(skew[foot], air_goal, smoothstep(HELD, FREE, high[foot]) * (1.0 - exp(-seconds / COMES_ROUND)))
	_leave_behind(by, high, release)
	var over := 0.0
	if _up >= 0:
		_into += seconds * _haste
		var way := minf(_into / SWING, 1.0)
		if way > 0.5:
			var grip := 1.0 if high.is_empty() else 1.0 - smoothstep(HELD, FREE, high[_up]) * release
			_to -= by * grip
		elif release > 0.0 and not high.is_empty() and high[_up] > HELD:
			_to = lerpf(_to, 0.0, release)
		_carry(way)
		if way < 1.0:
			return
		over = _into - SWING
		_up = -1
	if _pace == 0.0 and maxf(absf(skew[0]), absf(skew[1])) < LEAST:
		return
	# The one the body has left furthest behind comes next; never start a ground step on a kicking foot in the air.
	var next := 0 if absf(skew[0] - lead) >= absf(skew[1] - lead) else 1
	if release > 0.0 and not high.is_empty() and high[next] > HELD:
		return
	if absf(skew[next] - lead) > (LETS if _pace != 0.0 else 0.0):
		_up = next
		_from = skew[next]
		_to = lead
		_into = over
		var last := _haste
		_haste = clampf(absf(_pace) * SWING / OVER_A_STEP, 1.0, HURRIES)
		_into *= _haste / last
		_carry(_into / SWING)


## Has the foot in the air be `way` of its step on.
func _carry(way: float) -> void:
	skew[_up] = lerpf(_from, _to, smoothstep(0.0, 1.0, way))
	lifts[_up] = minf(LIFT, 0.3 * absf(_from - _to)) * sin(PI * way)


func _leave_behind(by: float, high: Array[float], release: float) -> void:
	for foot in 2:
		var grip := 1.0 if high.is_empty() else 1.0 - smoothstep(HELD, FREE, high[foot]) * release
		skew[foot] = clampf(skew[foot] - by * grip, -FURTHEST, FURTHEST)


func reset() -> void:
	skew = [0.0, 0.0]
	lifts = [0.0, 0.0]
	_up = -1
	_into = 0.0
	_from = 0.0
	_pace = 0.0
	_since = 0.0
	_to = 0.0
	_haste = 1.0


func is_askew() -> bool:
	return skew != [0.0, 0.0] or lifts != [0.0, 0.0]
