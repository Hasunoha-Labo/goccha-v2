extends RefCounted
## Where in its clip a creature's level swing is, for any times, any half of a fan and any side the
## record and the world give it, and for one that a stone stops. The clip turns the end of what the body
## holds evenly from one side to the other between its marks, further than any fan, and its meta says from
## which angle to which (`sweep`); so an angle is a moment of the clip, and nothing here knows how the body
## is posed for it. Every course is a closed form in the seconds of its phase.
##
## The world tells of a swing, in its windup, its strike and its recovery, as `observed.sweep`:
## `reach`: from the middle of the body to the end of what it holds, in the world's units;
## `half`: half the fan [rad]; `side`: which side it begins at, 1 the body's right and -1 its left;
## `strike`: how many ticks the whole fan takes; `stop`: how far round from the side it began at
## something stopped it [rad], missing for one that nothing stops. A stopped strike ends as it is stopped.

## A body that has to reach further than its clip steps in by the rest, and turns what it holds so that the
## end is where the world has it, seen from where the world has the body.

const TICK := 1.0 / 64.0
## The end comes round to where the blow begins in the last of its windup, and in no more than this [s].
const RUSHES := 0.42
## It carries on beyond the blow for this share of the recovery, and no longer than the second [s].
const CARRIES := Vector2(0.3, 0.34)
## One that is stopped stands dead still against it for a moment [s], is then thrown back so far [rad],
## this quickly [s], and is drawn back the way it came once it has STUCK, for the first share of its recovery.
const HARD := 0.1
const THROWN := 0.24
const THROWS := 0.03
const STUCK := 0.3
const DRAWS := 0.55
## How long the shock of it goes through the body [s].
const SHAKES := 0.09

## The marks of the clip [s], where the end is at the first and at the last of its blow [rad to the left
## of ahead], where its carrying on is spent and where it ends [s].
var _hold: float
var _contact: float
var _over: float
var _from: float
var _to: float
var _reach: float
var _spent: float
var _end: float


func _init(marks: Dictionary, told: Dictionary, fps: float, end: float) -> void:
	_hold = marks.telegraph_hold
	_contact = marks.contact
	_over = marks.emit_stop
	_from = deg_to_rad(told.from_deg)
	_to = deg_to_rad(told.to_deg)
	_reach = told.reach_m
	_spent = float(told.spent_frame) / fps
	_end = end


## Half of the widest fan the clip goes over [rad].
func widest() -> float:
	return minf(absf(_from), absf(_to))


## How far ahead of its place the body stands to strike [m], less than nothing for one that keeps back.
func steps_in(sweep: Dictionary) -> float:
	return float(sweep.reach) / GocchaExplore.UNITS_PER_TILE - _reach


## The moment of the clip at which the end is `angle` round from the side the fan begins at.
func moment(angle: float, sweep: Dictionary) -> float:
	var off := float(sweep.half) - angle
	var drawn := off + asin(clampf(steps_in(sweep) / _reach * sin(off), -1.0, 1.0))
	return _contact + (_over - _contact) * clampf((absf(_from) - drawn) / absf(_to - _from), 0.0, 1.0)


## How fast the clip runs at the `angle` of a strike, in seconds of it a second.
func pace(angle: float, sweep: Dictionary) -> float:
	const NEAR := 0.01
	var full := 2.0 * float(sweep.half)
	var from := clampf(angle - NEAR, 0.0, full - 2.0 * NEAR)
	return (moment(from + 2.0 * NEAR, sweep) - moment(from, sweep)) / (2.0 * NEAR) * full / (int(sweep.strike) * TICK)


## `progress` of a windup of `span` seconds, that is drawn to its hold by `drawn` so far.
func windup(progress: float, span: float, drawn: float, rush: float, sweep: Dictionary) -> float:
	var from := maxf(rush, 1.0 - RUSHES / maxf(span, TICK))
	var at := _hold * drawn
	if progress <= from:
		return at
	return _pass(_hold, moment(0.0, sweep), 0.0, pace(0.0, sweep) * (1.0 - from) * span, (progress - from) / (1.0 - from))


## `seconds` into the strike. It stands still where it was stopped.
func strike(seconds: float, sweep: Dictionary) -> float:
	var angle := 2.0 * float(sweep.half) * seconds / (int(sweep.strike) * TICK)
	return moment(minf(angle, sweep.get("stop", 2.0 * float(sweep.half))), sweep)


## `progress` of a recovery of `span` seconds that nothing stopped.
func recover(progress: float, span: float, sweep: Dictionary) -> float:
	var carries := minf(CARRIES.x, CARRIES.y / maxf(span, TICK))
	var from := moment(2.0 * float(sweep.half), sweep)
	var on := 0.6 * (_end - _spent) * carries / (1.0 - carries)
	if progress < carries:
		return _pass(from, _spent, pace(2.0 * float(sweep.half), sweep) * carries * span, on, progress / carries)
	return _pass(_spent, _end, 0.6 * (_end - _spent), 0.0, (progress - carries) / (1.0 - carries))


## The same of one that was stopped: {at} the moment of the clip while it is drawn back, and then {back},
## how much of the way home from there it has come.
func stopped(progress: float, span: float, sweep: Dictionary) -> Dictionary:
	var seconds := progress * span
	var stuck := minf(STUCK, 0.35 * DRAWS * span)
	var thrown := maxf(seconds - minf(HARD, 0.35 * stuck), 0.0) / THROWS
	var angle: float = float(sweep.stop) - minf(THROWN, 0.5 * float(sweep.stop)) * (1.0 - (1.0 + thrown) * exp(-thrown))
	var way := clampf((seconds - stuck) / maxf(DRAWS * span - stuck, TICK), 0.0, 1.0)
	return {"at": lerpf(moment(angle, sweep), _contact, smoothstep(0.0, 1.0, way)),
		"back": clampf((progress - DRAWS) / (1.0 - DRAWS), 0.0, 1.0)}


## How far the shock of it has the body by now: it goes on with the swing at first, 1 at most, and back.
static func shock(seconds: float) -> float:
	return 1.9 * exp(-seconds / SHAKES) * sin(seconds * 30.0)


## From `a` to `b`, setting off with the slope `out` and arriving with `into`, never beyond either.
static func _pass(a: float, b: float, out: float, into: float, t: float) -> float:
	var most := 3.0 * absf(b - a)
	return _curve(a, b, clampf(out, -most, most), clampf(into, -most, most), clampf(t, 0.0, 1.0))


static func _curve(a: float, b: float, out: float, into: float, t: float) -> float:
	var s := t * t
	var c := s * t
	return a * (2.0 * c - 3.0 * s + 1.0) + out * (c - 2.0 * s + t) + b * (3.0 * s - 2.0 * c) + into * (c - s)
