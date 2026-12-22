extends RefCounted
## What a blow does to the body it fells, read off the attack itself: how fast and which way the
## striking part goes as it lands, and where on the body that is. A sword swept down, a thrust, a
## horn tossed up and a bite each fell a body their own way, and nothing is written per attack.

## The attack is looked at over the last LOOKS of these before it lands [s]: the part has slowed
## by the frame of contact, where the body stops it.
const STEP := 0.02
const LOOKS := 10
## A part this fast strikes with force 1 [m/s]; the force goes with the square root of the speed.
const PLAIN_SPEED := 6.0
const LEAST_FORCE := 0.8
const MOST_FORCE := 1.5

## In the world: the way the striking part went, and the level way from the striker to the body.
var motion := Vector3.ZERO
var toward := Vector3.ZERO
## Where it landed, from the spot the body stands on.
var at := Vector3.ZERO
var force := 1.0


## An attack in the striker's own frame (+Z ahead): {motion, speed, at}. `pose` shows the attack
## at a moment and `tip` then tells where the striking part is.
static func measure(pose: Callable, tip: Callable, contact: float) -> Dictionary:
	var fastest := Vector3.ZERO
	var last := Vector3.INF
	for i in range(LOOKS, -1, -1):
		pose.call(maxf(contact - i * STEP, 0.0))
		var now: Vector3 = tip.call()
		if last.is_finite() and (now - last).length() > fastest.length():
			fastest = now - last
		last = now
	return {"motion": fastest.normalized(), "speed": fastest.length() / STEP, "at": last}


## That attack by a striker at `from` onto a body at `onto`, on whose near side it lands: `girth`
## from its middle and between `low` and `high` above its feet, where there is body to strike.
static func landed(attack: Dictionary, from: Transform3D, onto: Vector3, girth: float, low: float, high: float) -> RefCounted:
	var blow := new()
	blow.toward = onto - from.origin
	blow.toward.y = 0.0
	blow.toward = blow.toward.normalized() if blow.toward.length_squared() > 0.0001 else from.basis.z.normalized()
	blow.motion = (from.basis * (attack.motion as Vector3)).normalized()
	blow.at = -blow.toward * girth
	blow.at.y = clampf((from * (attack.at as Vector3)).y - onto.y, low, high)
	blow.force = clampf(sqrt(attack.speed / PLAIN_SPEED), LEAST_FORCE, MOST_FORCE)
	return blow


## For a body whose blow nobody saw: a plain one, level, from the front of a body facing
## `heading`.
static func unseen(heading: float, girth: float, chest: float) -> RefCounted:
	var blow := new()
	blow.toward = -Vector3(sin(heading), 0.0, cos(heading))
	blow.motion = blow.toward
	blow.at = Vector3.UP * chest - blow.toward * girth
	return blow


## The same blow come from `angle` further round [rad].
func turned(angle: float) -> RefCounted:
	var blow := new()
	blow.motion = motion.rotated(Vector3.UP, angle)
	blow.toward = toward.rotated(Vector3.UP, angle)
	blow.at = at.rotated(Vector3.UP, angle)
	blow.force = force
	return blow
