extends RefCounted
## Has a body that hears turn its head to what it heard. All of it stops for a moment; then the head comes
## round most of the way at once, and slowly the rest, one ear lower. When nothing more is heard it goes
## back. Display only: what it does about it is the world's. A row of creature_bodies.gd says which
## bones turn and how much of the way each makes (`listens`). A closed form in the clock.

## The head goes no further round than this [rad].
const FURTHEST := 1.2
## It starts after the first, is most of the way there after the second and all of it after the last [s].
const STARTS := 0.13
const COMES := 0.36
const SEARCHES := 0.62
const FINDS := 1.35
const MOST := 0.72
## How far the ear goes down [rad].
const TIPS := 0.16
## It goes back after so long, and takes this long [s].
const WAITS := 3.4
const GOES_BACK := 1.5
## It leaves off for a blow of its own and takes up again after it within this [s].
const LEAVES := 0.35

var _shares: Dictionary
var _at := -INF
var _from := Vector2.ZERO
var _to := Vector2.ZERO


func _init(shares: Dictionary) -> void:
	_shares = shares


## The turn of each bone at `clock`. `heard` is {toward, at}: the way the last sound came from [rad about +Y,
## in the world] and when [s], or {}; the body faces `heading`.
func turns(heard: Dictionary, heading: float, clock: float, share: float) -> Dictionary:
	if not heard.is_empty() and heard.at != _at:
		_from = _turned(heard.at)
		var off := clampf(wrapf(float(heard.toward) - heading, -PI, PI), -FURTHEST, FURTHEST)
		_to = Vector2(off, -signf(off) * TIPS * minf(absf(off) / 0.5, 1.0))
		_at = heard.at
	var now := _turned(clock) * share
	if now.length() < 0.0005:
		return {}
	var out := {}
	for bone: String in _shares:
		out[bone] = Quaternion(Vector3.UP, now.x * _shares[bone]) * Quaternion(Vector3.BACK, now.y * _shares[bone])
	return out


## Round to the left and over [rad].
func _turned(clock: float) -> Vector2:
	if not is_finite(_at):
		return Vector2.ZERO
	var t := clock - _at
	var round := MOST * smoothstep(STARTS, COMES, t) + (1.0 - MOST) * smoothstep(SEARCHES, FINDS, t)
	var over := smoothstep(SEARCHES - 0.1, FINDS - 0.2, t)
	return Vector2(lerpf(_from.x, _to.x, round), lerpf(_from.y, _to.y, over)) * (1.0 - smoothstep(WAITS, WAITS + GOES_BACK, t))
