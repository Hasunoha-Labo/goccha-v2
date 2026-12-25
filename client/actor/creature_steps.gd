extends RefCounted
## How the feet of a many-legged body go with it as it turns: they hold the ground they stand on, and
## step after it one tripod at a time, so that the body never spins over them like a plate. The feet
## of a walk are lifted by its own clip, those of a body that stands by this.
## Display only: the world never hears of it.
##
## A body on two legs whose row has `rounds` (creature_bodies.gd) steps so too, each foot for itself.
##
## Of the bodies whose row has `planted` feet this turns those without a `gait`, which is the beetle alone: its clip has the feet, and this is laid over it. Those with a `gait` find every step by
## many_legs.gd, turns too. That rule walks the beetle as well (tests/many_legs_body.gd), only it looks different
## then. Once the beetle gets a `gait`, only those on two legs need this. The bat hangs in the air and steps with neither.

## How long a tripod is in the air as a standing body turns, half a step cycle at the quickest walk [s].
const SWING := 0.125
## How long the quickest walk has one on the ground [s].
const STANDS := 0.16
## A tripod steps once it is so far askew, and once the body has come round, however little [rad].
const LETS := 0.1
## The furthest a leg is drawn askew: beyond it the foot is dragged along [rad].
const FURTHEST := 0.75
## The same of one of two, which has nothing beside it but the other.
const FURTHEST_OF_TWO := 1.1
## The body turns no further over a step of such a foot [rad], but for one that would have to go so much quicker.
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

## How far round the body's middle each tripod stands from where the motion shown has it [rad], and
## how high it is lifted over that [m].
var skew: Array[float] = [0.0, 0.0]
var lifts: Array[float] = [0.0, 0.0]
var _up := -1
var _into := 0.0
var _from := 0.0
var _pace := 0.0
var _since := 0.0
## Of a body on two legs: from halfway on, a lifted foot goes to one spot on the ground however the body turns on
## meanwhile, so that it does not slide as it comes down.
var _two := false
var _to := 0.0
var _haste := 1.0
var _furthest := FURTHEST


func _init(two := false) -> void:
	_two = two
	_furthest = FURTHEST_OF_TWO if two else FURTHEST


## The body turned `by` in `seconds`. `high` is how high its walk has each tripod
## over the ground [m], empty as it stands.
func turn(by: float, seconds: float, high: Array[float] = []) -> void:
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
	var lead := clampf(0.5 * _pace * (SWING if high.is_empty() else STANDS), -0.5 * _furthest, 0.5 * _furthest)
	if _two and _up < 0:
		# Half a step more, for the body goes on over the spot it steps to.
		lead = clampf(2.0 * lead, -0.5 * _furthest, 0.5 * _furthest)
	if _two and _pace == 0.0:
		for foot in 2:
			if foot != _up and absf(skew[foot]) < LEAST:
				skew[foot] = move_toward(skew[foot], 0.0, 0.25 * seconds)
	# A walk that has only begun lifts none yet.
	if _up < 0 and not high.is_empty() and maxf(high[0], high[1]) > HELD:
		for tripod in 2:
			skew[tripod] = lerpf(skew[tripod], lead, smoothstep(HELD, FREE, high[tripod]) * (1.0 - exp(-seconds / COMES_ROUND)))
		_leave_behind(by)
		return
	_leave_behind(by)
	var over := 0.0
	if _up >= 0:
		_into += seconds * _haste
		var way := minf(_into / SWING, 1.0)
		if not _two:
			_to = lead
		elif way > 0.5:
			_to -= by
		_carry(way)
		if way < 1.0:
			return
		over = _into - SWING
		_up = -1
	if _two and _pace == 0.0 and maxf(absf(skew[0]), absf(skew[1])) < LEAST:
		return
	# The one the body has left furthest behind comes next.
	var next := 0 if absf(skew[0] - lead) >= absf(skew[1] - lead) else 1
	if absf(skew[next] - lead) > (LETS if _pace != 0.0 else 0.0):
		_up = next
		_from = skew[next]
		_to = lead
		_into = over
		if _two:
			var last := _haste
			_haste = clampf(absf(_pace) * SWING / OVER_A_STEP, 1.0, HURRIES)
			_into *= _haste / last
			_carry(_into / SWING)


## Has the foot in the air be `way` of its step on.
func _carry(way: float) -> void:
	skew[_up] = lerpf(_from, _to, smoothstep(0.0, 1.0, way))
	lifts[_up] = minf(LIFT, 0.3 * absf(_from - _to)) * sin(PI * way)


func _leave_behind(by: float) -> void:
	for tripod in 2:
		skew[tripod] = clampf(skew[tripod] - by, -_furthest, _furthest)


func is_askew() -> bool:
	return skew != [0.0, 0.0] or lifts != [0.0, 0.0]
