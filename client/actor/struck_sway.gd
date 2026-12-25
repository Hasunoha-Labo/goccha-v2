extends RefCounted
## How a body that stays up gives way to the blows it takes (#136), the hero and every creature
## alike: the way the striking part went and where it landed (fall_blow.gd) make the body lean,
## twist and sink, and it swings back over feet that stay where they stand; one its leg no longer
## reaches is dragged along and comes back with the body. Display only: the world never hears of
## it, and a blow of the body's own goes on.
##
## The combat view tells one of these what befalls one body and has it look at a moment; the
## figure then asks how far each part goes. It is a closed form in the clock, so a pause, a
## slowed world and any frame rate show the same, and blows add up, so a second one takes over
## from the first without a jump. A row says how much of it each part takes:
## `shift`: how far the body goes with the blow, `sink`: how far down [m];
## `holds`: the force its legs stand up to, without it any: a harder blow whips its head more and moves
## the rest of it no further;
## `omega`, `zeta`: how quickly it swings [rad/s] and how soon that is spent;
## `lean`: how far a bone tips with the blow, `twist`: how far it turns with one that lands beside
## the middle, `whip`: how far a head lags and then snaps after, `trail`: how much of the lean what
## hangs from a bone gives back [rad]; `squash`: how much flatter a soft body gets.

const Blow := preload("res://actor/fall_blow.gd")
const Joins := preload("res://actor/creature_joins.gd")

## The swing is over by then; it begins to be faded out at the first [s].
const FADES := 0.35
const LASTS := 0.65
## What whips and trails is this far behind the body [s].
const LAG := 0.045
## The level way a body gives is that of the striker and that of the striking part in these shares.
const TOWARD := 0.6
const ALONG := 0.7
## A blow landing this far beside the middle twists in full [m].
const BESIDE := 0.2
## A blow that comes up from below still has the body sink by this much of a blow straight down.
const LEAST_SINK := 0.25
## A blow of the body's own lands where and when the world has it: between these shares of its
## windup all it took before is stilled, and stays so.
const STILLED := Vector2(0.76, 0.96)
## What was still swinging as the body was felled is gone so long into its fall [s].
const LETS_GO := 0.15
## The face shows the pain so long [s].
const PAIN := 0.38

## Each blow still felt: {tick, blow, scale}, and, as last looked at, {seconds, amount}.
var _blows: Array[Dictionary] = []
## The hitstops of this body, one after another: from which tick, for how many.
var _stops: Array[Vector2] = []
## The ticks its own last attack was raised at and lands at.
var _raised := -INF
var _lands := -INF


## A blow taken at `tick`; `scale` is how much of it the armour let through.
func take(tick: int, blow: Blow, scale: float) -> void:
	_blows.append({"tick": tick, "blow": blow, "scale": scale, "seconds": 0.0, "amount": 0.0})


## The body stands still for `ticks` from `tick` on, and so does what it still feels.
func stop(tick: int, ticks: float) -> void:
	var from := float(tick)
	if not _stops.is_empty():
		from = maxf(from, _stops[-1].x + _stops[-1].y)
	if tick + ticks > from:
		_stops.append(Vector2(from, tick + ticks - from))


func holds(tick: int) -> bool:
	return _stops.any(func(held: Vector2) -> bool: return tick > held.x and tick <= held.x + held.y)


## Has the blows be as they are at `clock` [ticks], the world showing the body as `row`.
func look(row: Dictionary, clock: float, tps: float) -> void:
	if row.phase == "windup":
		_raised = row.phase_start_tick
		_lands = row.phase_end_tick
	elif row.phase == "strike":
		_lands = maxf(_lands, row.phase_start_tick)
	var now := clock
	var left := 1.0
	if row.phase == "fallen":
		now = minf(clock, row.phase_start_tick)
		left = 1.0 - smoothstep(0.0, LETS_GO, _ran(row.phase_start_tick, clock) / tps)
	var stilled := smoothstep(STILLED.x, STILLED.y, (now - _raised) / maxf(_lands - _raised, 1.0)) if _raised < _lands else 1.0
	for struck in _blows:
		struck.seconds = _ran(struck.tick, now) / tps
		struck.amount = struck.scale * left * (1.0 - stilled if struck.tick < _lands else 1.0)
	_blows = _blows.filter(func(struck: Dictionary) -> bool: return struck.seconds < LASTS and struck.amount > 0.0)


## The ticks from one to another, less those the body stood still for.
func _ran(from: float, to: float) -> float:
	var ran := maxf(to - from, 0.0)
	for held in _stops:
		ran -= maxf(minf(to, held.x + held.y) - maxf(from, held.x), 0.0)
	return ran


func is_over() -> bool:
	return _blows.is_empty()


## Out to 1 and back, `seconds` after the blow: nothing as it lands.
static func swing(seconds: float, omega: float, zeta: float) -> float:
	if seconds <= 0.0:
		return 0.0
	var damped := omega * sqrt(1.0 - zeta * zeta)
	var top := atan2(damped, zeta * omega) / damped
	var peak := exp(-zeta * omega * top) * sin(damped * top)
	return exp(-zeta * omega * seconds) * sin(damped * seconds) / peak * (1.0 - smoothstep(FADES, LASTS, seconds))


## How far the parts of `row` go now in a body whose own frame `into` leads to from the world's:
## {shift [m], turns: {bone: axis * angle}, flat, swung}, or nothing when it stands as it would.
## `swung` is how far it swings out, 1 for a plain blow at its furthest.
func course(row: Dictionary, into: Basis) -> Dictionary:
	var shift := Vector3.ZERO
	var turns := {}
	var swung := 0.0
	for struck in _blows:
		var blow: Blow = struck.blow
		var force: float = struck.amount * blow.force
		if struck.seconds <= 0.0:
			continue
		var carried := minf(force, struck.amount * float(row.holds)) if row.has("holds") else force
		var x := swing(struck.seconds, row.omega, row.zeta)
		var late := swing(struck.seconds - LAG, row.omega, row.zeta)
		var toward := into * blow.toward
		var motion := into * blow.motion
		var at := into * blow.at
		# A blade may be on its way back past the striker's side: only what drives on counts.
		var level := Vector3(motion.x, 0.0, motion.z)
		level -= toward * minf(level.dot(toward), 0.0)
		var way := (toward * TOWARD + level * ALONG).normalized()
		var over := Vector3.UP.cross(way)
		var twist := Vector3.UP * clampf((at.z * motion.x - at.x * motion.z) / BESIDE, -1.0, 1.0)
		for bone: String in row.lean:
			_add(turns, bone, over * carried * x * float(row.lean[bone]))
		for bone: String in row.twist:
			_add(turns, bone, twist * carried * x * float(row.twist[bone]))
		for bone: String in row.whip:
			_add(turns, bone, (over + twist * 0.6) * force * (late - 0.45 * x) * float(row.whip[bone]))
		for bone: String in row.trail:
			_add(turns, bone, -over * carried * (x - 0.5 * late) * float(row.trail[bone]))
		# The hardest blow swings as a softer one does and never carries it further than a body may
		# be drawn off its place.
		shift += way * x * minf(carried * float(row.shift), Joins.FURTHEST)
		shift.y -= carried * x * float(row.sink) * maxf(-motion.y, LEAST_SINK)
		swung += force * x
	if turns.is_empty():
		return {}
	# Blows that come one upon another drive it no further than the hardest does alone.
	for bone: String in turns:
		var most := 0.0
		for part: String in ["lean", "twist", "whip", "trail"]:
			most += absf(row[part].get(bone, 0.0))
		turns[bone] = (turns[bone] as Vector3).limit_length(most * Blow.MOST_FORCE)
	swung = clampf(swung, -Blow.MOST_FORCE, Blow.MOST_FORCE)
	return {"shift": within(Vector3.ZERO, shift), "turns": turns, "flat": swung * float(row.get("squash", 0.0)), "swung": swung}


## What of `shift` a body already drawn `off` its place can go: together no further across the
## ground than one may be drawn, or than it is already.
static func within(off: Vector3, shift: Vector3) -> Vector3:
	var level := Vector2(off.x, off.z)
	var kept := (level + Vector2(shift.x, shift.z)).limit_length(maxf(Joins.FURTHEST, level.length())) - level
	return Vector3(kept.x, shift.y, kept.y)


static func _add(turns: Dictionary, bone: String, turn: Vector3) -> void:
	turns[bone] = (turns.get(bone, Vector3.ZERO) as Vector3) + turn


static func turned(turn: Vector3) -> Quaternion:
	var angle := turn.length()
	return Quaternion(turn / angle, angle) if angle > 0.00001 else Quaternion.IDENTITY


## How hard the blows still press on what gives way at once, gone `over` seconds after each lands:
## level, in the world.
func press(over: float) -> Vector3:
	var out := Vector3.ZERO
	for struck in _blows:
		out += (struck.blow as Blow).toward * float(struck.amount) * (1.0 - smoothstep(0.0, over, struck.seconds))
	return out.limit_length(1.0)


func is_in_pain() -> bool:
	return _blows.any(func(struck: Dictionary) -> bool: return struck.seconds < PAIN)
