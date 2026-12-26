extends RefCounted
## How a body on many legs walks (#423): one rule for any number of pairs, which knows of a leg only where
## its hip is, where its foot stands at rest, how long and how thick it is, and of the body only where each
## foot's place at rest goes over the ground. It takes what follows from how such animals walk:
##
## A foot on the ground stays where it is in the world until it lifts, and then goes to where its place will
## be when it lands, half a stance ahead. A leg swings as fast as its length lets it, so a slow body has its
## feet longer on the ground; at a run, where a foot stands no longer than it swings, the swing gets shorter.
## How far a stance carries is what the leg reaches and what its neighbour leaves free beside it.
## Neighbours on a side do not lift together, nor do the two of a pair: at a walk and faster every second
## foot goes at once (three of six, four of eight), and the slower it goes the more the lifts of a side run
## from the last leg to the first, one after the other.
##   Tetrapods of the spider, duty 0.53 to 0.68 with speed, which grows by stride and by cadence: Spagna et al.
##   2011 (doi 10.1636/B10-45.1) and doi 10.1155/2019/3930482 (PMC6935789). Neighbours half a cycle apart in the
##   scorpion: Bowerman 1975 (doi 10.1007/BF00614529). Feet of one group a tenth of a cycle apart: doi
##   10.1242/jeb.243930. The crab sideways, one side pulling and one pushing: Blickhan & Full 1987
##   (doi 10.1242/jeb.130.1.155). Where between them the row of single lifts takes over is not measured there:
##   it is drawn from what each duty leaves room for.
## Turning on the spot, going aside and going back are the same: the places move, so the feet step.
## It is for every body whose row has a `gait` (creature_bodies.gd).
##
## State changes once a tick of the world, and in between everything is a closed form of the clock, so any
## frame rate shows the same. Points are in the world, level; their y is the height over the ground.

const TICK := 1.0 / 64.0
const GRAVITY := 9.8
## A swing takes so many times the root of the leg's length over gravity. By the iron beetle's walk,
## whose legs of 0.40 m swing in 0.105 s.
const SWING := 0.52
## How much of a leg's length it stretches to, and how much of where its foot stands at rest it draws in to.
const STRETCH := 0.84
const DRAWN_IN := 0.42
## How much further from its hip than folded right up a leg keeps its foot, of its length.
const FOLDS := 0.12
## Pulled out this far in so long a time [s], or this near to under the hip [of how near it may come], as at a
## start quicker than the legs, a foot lifts whether or not its neighbours are up.
const PULLED := 0.93
const SOON := 2.0 * TICK
const PRESSED := 1.1
## No foot comes down nearer to under its hip than this [of how near it may come].
const CLEARS := 1.3
## How far round its hip from straight aside a leg goes, for its body has a trunk ahead of there and behind, as a
## slope: 65 degrees.
const ASIDE := 2.1
## From which fold on, of its length, a leg's shin goes back past the hip into the body where its foot comes near.
const FOLDS_BACK := 0.38
## The foot of such a leg that is further round than it ever goes on its own, as one that has crossed before the body
## in a blow is, comes back round its hip and not straight past it: from the first on more and more, wholly at the
## second [rad].
const CROSSED := Vector2(1.6, 2.0)
## What stays free between two legs beside each other at the ends of their stances, and as one comes down [m].
const FREE := 0.01
const LANDS_FREE := 0.02
## How far a stance carries at a crawl, of what it does at a run.
const CRAWL := 0.62
## Below this a body stands and at this it takes whole steps [m/s].
const STANDS := 0.05
const STEPS := 0.3
## How high a foot is lifted, of the length of its leg; less in a swing shorter than the leg would take.
const LIFT := 0.13
## The duty from which the lifts of a side begin to run one after the other, and how much they do before.
const ROWS := 0.68
const EARLY := 0.2
## How uneven steps are: in reach, to the side, in height and in time.
const UNEVEN := Vector4(0.07, 0.03, 0.16, 0.07)
## A foot this near to its place stays there when the body stands [m]; one further off steps home, but
## not before the body has stood so long [s].
const NEAR := 0.025
const SETTLES := 0.06
## Over how many ticks the pace of a place is taken.
const PACE := 2
## A foot in the air is down by the time one beside it has to lift, which is so far behind its place then
## [of a stance], but no swing is shorter than this [s].
const DUE := 0.58
const LEAST_SWING := 3.0 * TICK
## Where the world turns the body so fast that its places go round it at the first of these, a swing gets shorter
## still, and by the second as short as the third: feet beside each other go round one after the other, and the less
## the body turns while one is up, the less they come near each other. The more of its way is straight on, the less
## that counts, for its stance is short already [m/s; s].
const TURNS := Vector2(0.3, 1.5)
const LEAST_TURNING := 2.0 * TICK
## Only one that waits at the end of its reach has it swing in less than this, of what its leg would take.
const HURRIES := 0.5
## A foot lets one beside it go first that is due so much sooner [of a swing].
const WAITS := 0.3
## The furthest the places may go in a tick: a body put elsewhere stands there [m].
const FURTHEST := 0.45
## A foot makes the gestures of a stand from when they have it this near to its place [m].
const JOINS_IN := 0.002
## The feet that go first to where a clip has them are there by this much of the time it takes over all of them.
const FIRST := 0.55
## How far a foot coasts at most that slows down as `x * (1 - x)^4` does, of the way it would go at its pace in that
## time: the peak of that, at a fifth.
const COASTS := 0.2 * 0.8 ** 4
## How much of the way to the middle of the feet that carry it the body goes.
const LEANS := 0.1

## The numbers of the last tick, for tests and films: how fast the fastest place goes [m/s], how long a foot
## stands and swings [s], how far a stance carries [m] and how much later than the next behind a leg lifts.
var pace := 0.0
var stands := INF
var swings := 0.0
var stance := 0.0
var lag := 0.5
var _least := LEAST_SWING

var _pairs: int
var _lengths: PackedFloat32Array
## How far a leg goes to either side of itself, x its upper part and y its end [m].
var _thick: PackedVector2Array
## How near to under its hip a foot may come [m].
var _near: PackedFloat32Array
## How far out the knee is, of the way to the foot.
var _knees: PackedFloat32Array
## Whether the leg is one that FOLDS_BACK.
var _back: Array[bool] = []
var _own: float
var _tick := -1
var _phase := 0.0
var _moving := false
var _stood := 0
## Where the places were, newest last.
var _trail: Array[PackedVector3Array] = []
## Which way the body faced then [rad].
var _faced := PackedFloat32Array()
## Each foot: which way it goes, from where to where along that it may stand off its place, and the middle of
## its stance off it.
var _ways := PackedVector3Array()
var _reaches := PackedVector2Array()
var _middles := PackedVector3Array()
## Each leg: straight out of the body.
var _sides := PackedVector3Array()
var _hips := PackedVector3Array()
## How each foot's place really goes now, whatever pace the body is about to go at [m/s].
var _goes := PackedVector3Array()
## Each foot: where it stands or lifted from, where it goes, how high, how far through its swing it was at
## the last tick, 1 for one that stands, how much of it a second takes, and since when it stands.
var _from := PackedVector3Array()
var _to := PackedVector3Array()
var _high := PackedFloat32Array()
var _through := PackedFloat32Array()
var _rate := PackedFloat32Array()
var _down := PackedFloat32Array()
var _told := 0.0
var _taken := PackedInt32Array()
## When all of them were last found at home and still, INF while they are not.
var _rested := INF
## Which feet make the gestures of the stand by now.
var _joined: Array[bool] = []
var _seeded := 0.0
## How far the body leans now, and did as the feet were taken over.
var _leans := Vector3.ZERO
var _leant := Vector3.ZERO
## What a clip took over from, or empty; how long it takes over them, how fast each foot was about to go on in its
## swing then, how long it coasts on so and how high a clip had it [s, m/s, s, m].
var _left := PackedVector3Array()
var _hands := 0.0
var _swung := PackedVector3Array()
var _coasts := PackedFloat32Array()
var _held := PackedFloat32Array()


## Legs front to back, the left ones and then the right ones, as they stand: hips, knees and feet in one
## frame. `own` tells two bodies of a kind apart.
func _init(hips: PackedVector3Array, knees: PackedVector3Array, feet: PackedVector3Array, lengths: PackedFloat32Array,
		thick: PackedVector2Array, own := 0) -> void:
	_pairs = hips.size() / 2
	_lengths = lengths
	_thick = thick
	_own = fposmod(own * 0.7548777, 1.0)
	for i in hips.size():
		_knees.append(clampf(_level(knees[i] - hips[i]).length() / maxf(_level(feet[i] - hips[i]).length(), 0.001), 0.0, 1.0))
		var fold := absf(hips[i].distance_to(knees[i]) - knees[i].distance_to(feet[i]))
		_back.append(fold > FOLDS_BACK * lengths[i])
		var folded := fold + FOLDS * lengths[i]
		_near.append(minf(maxf(DRAWN_IN * _level(feet[i] - hips[i]).length(), sqrt(maxf(folded * folded - hips[i].y ** 2, 0.0))),
				0.8 * _level(feet[i] - hips[i]).length()))
		_taken.append(0)
		_joined.append(false)
	_ways.resize(hips.size())
	_reaches.resize(hips.size())
	_middles.resize(hips.size())
	_goes.resize(hips.size())
	_sides.resize(hips.size())


static func _level(way: Vector3) -> Vector3:
	return Vector3(way.x, 0.0, way.z)


## Which of the two groups that take turns a leg is of.
func group(leg: int) -> int:
	return (leg / _pairs + leg % _pairs) % 2


func is_known() -> bool:
	return not _from.is_empty()


## Has every foot stand where it is drawn now; one in the air goes on from there to its place.
func take(feet: PackedVector3Array, clock: float) -> void:
	_from = feet.duplicate()
	_to = feet.duplicate()
	_high.resize(feet.size())
	_through.resize(feet.size())
	_rate.resize(feet.size())
	_down.resize(feet.size())
	_tick = _whole(clock)
	for i in feet.size():
		_to[i].y = 0.0
		_high[i] = 0.5 * LIFT * _lengths[i]
		_through[i] = 0.0 if feet[i].y > 0.004 else 1.0
		_rate[i] = 1.0 / (1.2 * _swing(i))
		_down[i] = clock
	_told = clock
	_trail.clear()
	_faced.clear()
	_moving = false
	_rested = INF
	_stood = _tick
	_seeded = clock
	_leant = _leans
	_left.clear()


## The same for only the feet the shown gestures `by` have carried off their places.
func fold(by: PackedVector3Array, clock: float) -> void:
	var now := feet(clock, by)
	for i in by.size():
		if _joined[i] and by[i].length() > JOINS_IN:
			_from[i] = now[i]
			_through[i] = 0.0
			_rate[i] = 1.0 / _swing(i)
			_high[i] = minf(LIFT * _lengths[i], 0.45 * _level(by[i]).length())
	_pass_to(clock)
	_rested = INF


static func _whole(clock: float) -> int:
	return floori(clock / TICK + 0.001)


func _swing(leg: int) -> float:
	return SWING * sqrt(_lengths[leg] / GRAVITY)


## Has every swing be as far as it is at `clock`.
func _pass_to(clock: float) -> void:
	for i in _through.size():
		if _through[i] < 1.0:
			_through[i] = minf(_through[i] + (clock - _told) * _rate[i], 1.0)
			_down[i] = clock
	_told = clock


## Goes on to `clock`: each foot's place at rest is at `places` by now and its hip at `hips`. A body that still
## gathers itself to go `off` at a pace has its first feet out by then. The world has it face `heading`: its places
## go round it as well where it only brings its feet back under it, which has time.
func walk(clock: float, places: PackedVector3Array, hips: PackedVector3Array, heading: float, off := Vector3.ZERO) -> void:
	var now := _whole(clock)
	var known := not _trail.is_empty()
	var jumped := false
	if known:
		for i in places.size():
			jumped = jumped or _level(places[i] - _trail[-1][i]).length() > FURTHEST * maxf(now - _tick, 1)
	if _from.is_empty() or jumped or now < _tick or now - _tick > 64:
		take(places, clock)
		known = false
	if not known:
		_trail = [places.duplicate()]
		_faced = [heading]
		_tick = now
		return
	var last := _trail[-1]
	var faced := _faced[-1]
	var behind := now - _tick
	for step in range(1, behind + 1):
		var at := PackedVector3Array()
		for i in places.size():
			at.append(last[i].lerp(places[i], float(step) / behind))
		_trail.append(at)
		_faced.append(lerp_angle(faced, heading, float(step) / behind))
		if _trail.size() > PACE + 1:
			_trail.pop_front()
			_faced.remove_at(0)
		_tick += 1
		_step(_tick * TICK, at, hips, off)


func _step(clock: float, places: PackedVector3Array, hips: PackedVector3Array, off: Vector3) -> void:
	_pass_to(clock)
	_hips = hips
	var paces := PackedVector3Array()
	var over := (_trail.size() - 1) * TICK
	pace = 0.0
	for i in places.size():
		_sides[i] = _level(hips[i] - hips[(i + _pairs) % hips.size()])
		_goes[i] = _level(places[i] - _trail[0][i]) / over
		paces.append(_goes[i] if _goes[i].length_squared() >= off.length_squared() else off)
		pace = maxf(pace, paces[i].length())
	var middle := Vector3.ZERO
	var goes_on := Vector3.ZERO
	for i in places.size():
		middle += places[i] / places.size()
		goes_on += _goes[i] / places.size()
	var out := 0.0
	for i in places.size():
		out = maxf(out, _level(places[i] - middle).length())
	var round := absf(angle_difference(_faced[0], _faced[-1])) / over * out
	round *= round / maxf(round + goes_on.length(), 0.01)
	_least = lerpf(LEAST_SWING, LEAST_TURNING, smoothstep(TURNS.x, TURNS.y, round))
	var goes := pace > STANDS
	if goes:
		_measure(paces, places, hips)
	else:
		swings = _swing(0)
		stands = INF
		_middles.fill(Vector3.ZERO)
	if goes != _moving:
		_moving = goes
		_stood = _tick
		if goes:
			_set_off(clock, paces, places)
	if goes:
		_phase = fposmod(_phase + TICK / (stands + swings), 1.0)
		_rested = INF
	var by_need := range(places.size())
	by_need.sort_custom(func(a: int, b: int) -> bool: return _off(a, places) > _off(b, places))
	for i in places.size():
		_steer(i, places, paces, hips)
	for i: int in by_need:
		if _is_down(i) and (_goes_now(i, clock, places, paces, hips) if goes else _goes_home(i, places)):
			_lift(i, places, paces)
	if not goes and _rested == INF:
		var still := true
		for i in places.size():
			still = still and _is_down(i) and _off(i, places) <= NEAR
		if still:
			_rested = clock


## How long a foot stands and swings, how far that carries and how the lifts follow one another at these
## paces. What the tightest leg has room for sets the time of all.
func _measure(paces: PackedVector3Array, places: PackedVector3Array, hips: PackedVector3Array) -> void:
	swings = INF
	for i in places.size():
		swings = minf(swings, _swing(i))
	var shorts := PackedFloat32Array()
	for i in places.size():
		_ways[i] = paces[i].normalized()
		_reaches[i] = _reach(i, _ways[i], places, hips)
		shorts.append(_room(i, _ways[i], places, hips))
	var duty := 0.5
	# How long they stand and how near that brings them to one another hang together.
	for attempt in 3:
		stands = INF
		for i in places.size():
			if paces[i].length() >= 0.2 * pace:
				var room := minf(_reaches[i].y - _reaches[i].x, shorts[i] * duty / (1.0 - minf(lag, 0.5)))
				stands = minf(stands, room / paces[i].length())
		duty = maxf(stands / (stands + swings), 0.5)
	var quick := smoothstep(0.0, 0.75, swings / stands)
	# What a tick makes a foot late by is taken off.
	stands = maxf(stands - TICK, 0.5 * stands)
	# Nor is it worth lifting a foot for less than a swing takes at least, whatever comes near it.
	stands = maxf(stands * lerpf(CRAWL, 1.0, quick) * minf(pace / STEPS, 1.0), _least)
	swings = clampf(swings, _least, stands)
	stance = stands * pace
	# The middle of a stance is its foot's place, or as near to it as the leg can have it.
	for i in places.size():
		var half := 0.5 * stands * paces[i].length()
		_middles[i] = _ways[i] * clampf(0.0, _reaches[i].x + half, _reaches[i].y - half)
	duty = stands / (stands + swings)
	var most := 1.0 - 0.5 / _pairs
	var rows := lerpf(EARLY, 1.0, smoothstep(ROWS, most, duty))
	var wanted := lerpf(0.5, 1.0 - minf(duty, most), rows)
	lag = move_toward(lag, wanted, TICK) if _moving else wanted


## From where to where along `way`, off its place, the foot of a leg may stand, by what the leg reaches.
func _reach(leg: int, way: Vector3, places: PackedVector3Array, hips: PackedVector3Array) -> Vector2:
	var out := _level(places[leg] - hips[leg])
	var along := out.dot(way)
	var aside := out.length_squared() - along * along
	var far := sqrt(maxf((_lengths[leg] * STRETCH) ** 2 - hips[leg].y ** 2 - aside, 0.0))
	var near := sqrt(maxf(_near[leg] ** 2 - aside, 0.0))
	var reach := Vector2(-far, far)
	if near > 0.0:
		reach = Vector2(near, far) if along > 0.0 else Vector2(-far, -near)
	var round := _wedge(leg, out, way)
	reach = Vector2(maxf(reach.x, along + round.x), minf(reach.y, along + round.y))
	return Vector2(minf(reach.x - along, -0.02), maxf(reach.y - along, 0.02))


## From where to where along `way` a foot that is `out` from its hip may go before its leg is too far round.
func _wedge(leg: int, out: Vector3, way: Vector3) -> Vector2:
	var goes := Vector2(-INF, INF)
	for side: float in [-1.0, 1.0]:
		var edge := side * _sides[leg].cross(Vector3.UP) - ASIDE * _sides[leg]
		var over := edge.dot(out)
		var grows := edge.dot(way)
		if grows > 0.0001:
			goes.y = minf(goes.y, -over / grows)
		elif grows < -0.0001:
			goes.x = maxf(goes.x, -over / grows)
	return goes


## How much nearer along `way` a leg may come to those beside it than they are at rest. A stance may carry it
## further than that by as much of it as both are on the ground together, when they do not near each other.
func _room(leg: int, way: Vector3, places: PackedVector3Array, hips: PackedVector3Array) -> float:
	var out := _level(places[leg] - hips[leg])
	var room := INF
	for beside in [leg - 1, leg + 1]:
		if beside < 0 or beside >= places.size() or beside / _pairs != leg / _pairs:
			continue
		for part in 2:
			var wide := _thick[leg][part] + _thick[beside][part] + FREE
			var share := 1.0 if part == 1 else _knees[leg]
			var other := 1.0 if part == 1 else _knees[beside]
			var apart := _level(hips[beside] - hips[leg]) + _level(places[beside] - hips[beside]) * other - out * share
			var ahead := absf(apart.dot(way))
			var clear := wide * wide - (apart.length_squared() - ahead * ahead)
			if clear > 0.0:
				room = minf(room, (ahead - sqrt(clear)) / share)
	return maxf(room, 0.04)


## The group that is further behind goes first. Feet that were on their way home step anew from there.
func _set_off(clock: float, paces: PackedVector3Array, places: PackedVector3Array) -> void:
	var now := feet(clock)
	var behind := [0.0, 0.0]
	for i in places.size():
		var off := _to[i] - places[i] - _middles[i]
		behind[group(i)] -= off.dot(paces[i]) if _is_down(i) else 0.0
		if not _is_down(i):
			_from[i] = now[i]
			_through[i] = 0.0
			_rate[i] = _pace_of(i)
			_high[i] = LIFT * _lengths[i] * minf(1.0 / (_rate[i] * _swing(i)), 1.0)
	var last := _pairs - 1
	_phase = fposmod(-_turn_of(last if (group(last) == 0) == (behind[0] >= behind[1]) else _pairs + last), 1.0)


## Where in the cycle a leg is ahead of the last of the left ones.
func _turn_of(leg: int) -> float:
	return 0.5 * (leg / _pairs) - lag * (_pairs - 1 - leg % _pairs)


func _is_down(leg: int) -> bool:
	return _through[leg] >= 0.9999


func _off(leg: int, places: PackedVector3Array) -> float:
	return _level(_to[leg] - places[leg] - _middles[leg]).length()


## Whether those beside it on its side stand; with `across`, the other of its pair too.
func _is_free(leg: int, across: bool) -> bool:
	for beside in [leg - 1, leg + 1]:
		if beside >= 0 and beside < _to.size() and beside / _pairs == leg / _pairs and not _is_down(beside):
			return false
	return not across or _is_down((leg + _pairs) % _to.size())


func _goes_now(leg: int, clock: float, places: PackedVector3Array, paces: PackedVector3Array, hips: PackedVector3Array) -> bool:
	var out := _level(_to[leg] - hips[leg])
	if (out - paces[leg] * SOON).length_squared() + hips[leg].y ** 2 > (_lengths[leg] * PULLED) ** 2 \
			or (out - paces[leg] * TICK).length_squared() < (_near[leg] * PRESSED) ** 2:
		return true
	if not _is_free(leg, false):
		return false
	# One whose neighbour has to go before it would be back waits for it.
	var due := _due(leg, places, paces, hips)
	for beside in [leg - 1, leg + 1]:
		if beside >= 0 and beside < _to.size() and beside / _pairs == leg / _pairs:
			var others := _due(beside, places, paces, hips)
			if others < swings and others < due - WAITS * swings:
				return false
	var duty := stands / (stands + swings)
	var stood := clock - _down[leg]
	var behind := _behind(leg, places, paces)
	if fposmod(_phase + _turn_of(leg), 1.0) < (1.0 - duty) * 0.6 and stood > 0.3 * stands:
		return behind > -0.2 * stance
	# One left behind does not wait for its turn.
	return behind > 0.72 * stance or _off(leg, places) > 0.95 * stance or _lasts(leg, paces[leg], hips[leg]) < swings


## How long it is to the end of the stance of a foot, less than nothing for one that is late [s].
func _due(leg: int, places: PackedVector3Array, paces: PackedVector3Array, hips: PackedVector3Array) -> float:
	return minf((0.5 * stance - _behind(leg, places, paces)) / maxf(paces[leg].length(), 0.01), _lasts(leg, paces[leg], hips[leg]))


func _behind(leg: int, places: PackedVector3Array, paces: PackedVector3Array) -> float:
	return -(_to[leg] - places[leg] - _middles[leg]).dot(_ways[leg])


func _goes_home(leg: int, places: PackedVector3Array) -> bool:
	return (_tick - _stood) * TICK >= SETTLES and _off(leg, places) > NEAR and _is_free(leg, true)


## A number of the leg's next step that looks like chance, -1 to 1.
func _chance(leg: int, of: int) -> float:
	return 2.0 * fposmod(_own + _taken[leg] * 0.6180340 + leg * 0.3819660 * 1.7 + of * 0.4142136 + _taken[leg] * leg * 0.2360680, 1.0) - 1.0


func _lift(leg: int, places: PackedVector3Array, paces: PackedVector3Array) -> void:
	_taken[leg] += 1
	_from[leg] = _to[leg]
	_through[leg] = 0.0
	_rate[leg] = _pace_of(leg)
	_to[leg] = _goal(leg, places, paces)
	var far := _level(_to[leg] - _from[leg]).length()
	_high[leg] = LIFT * _lengths[leg] * (1.0 + UNEVEN.z * _chance(leg, 2)) * lerpf(0.45, 1.0, smoothstep(0.0, 0.2, far)) \
			* minf(1.0 / (_rate[leg] * _swing(leg)), 1.0)


## How much of its swing a leg makes in a second, now.
func _pace_of(leg: int) -> float:
	# At a run there is no time to be late in.
	var spare := clampf((stands - swings) / maxf(swings, 0.001), 0.0, 1.0) if _moving else 1.0
	return 1.0 / maxf(swings * (1.0 + UNEVEN.w * spare * _chance(leg, 3)) * (1.0 if _moving else 1.25), _least)


## Where a foot in the air comes down.
func _goal(leg: int, places: PackedVector3Array, paces: PackedVector3Array) -> Vector3:
	var goal := places[leg]
	goal.y = 0.0
	if _moving:
		var way := _ways[leg]
		var half := 0.5 * stance * paces[leg].length() / pace
		goal += _middles[leg] + _goes[leg] * (1.0 - _through[leg]) / _rate[leg] + way * half * (1.0 + UNEVEN.x * _chance(leg, 0) - UNEVEN.x)
		goal += Vector3(way.z, 0.0, -way.x) * half * UNEVEN.y * _chance(leg, 1)
	return goal


## A foot in the air follows its place until it comes down, and hurries for those that wait for it.
func _steer(leg: int, places: PackedVector3Array, paces: PackedVector3Array, hips: PackedVector3Array) -> void:
	if _is_down(leg):
		return
	if _moving:
		var rate := maxf(_pace_of(leg), _rate[leg])
		for beside in [leg - 1, leg + 1]:
			if beside >= 0 and beside < _to.size() and beside / _pairs == leg / _pairs and _is_down(beside):
				var due := (DUE * stance - _behind(beside, places, paces)) / maxf(paces[beside].length(), 0.001)
				rate = maxf(rate, minf((1.0 - _through[leg]) / maxf(due, TICK), 1.0 / (HURRIES * _swing(leg))))
				rate = maxf(rate, (1.0 - _through[leg]) / maxf(_lasts(beside, paces[beside], hips[beside]), TICK))
		_rate[leg] = minf(rate, 1.0 / minf(swings, LEAST_SWING))
		# What it has not risen by yet it goes without.
		if _through[leg] < 0.2:
			_high[leg] = minf(_high[leg], LIFT * _lengths[leg] / (_rate[leg] * _swing(leg)))
	# Late in its swing it only keeps to what its leg will reach where it lands.
	var goal := _goal(leg, places, paces) if _through[leg] < 0.75 else _to[leg]
	var hip := _level(hips[leg]) + _goes[leg] * (1.0 - _through[leg]) / _rate[leg]
	goal = _between(leg, goal, places, paces, hips)
	goal = hip + (goal - hip).limit_length(sqrt(maxf((_lengths[leg] * STRETCH) ** 2 - hips[leg].y ** 2, 0.0)))
	var slew := maxf(pace if _through[leg] >= 0.75 else 2.0 * pace, 1.0) * TICK
	_to[leg] += (goal - _to[leg]).limit_length(slew)


## The nearest to `goal` that a foot may land for its leg to keep clear of those beside it as they stand by then.
func _between(leg: int, goal: Vector3, places: PackedVector3Array, paces: PackedVector3Array, hips: PackedVector3Array) -> Vector3:
	var left := (1.0 - _through[leg]) / _rate[leg]
	var later := _goes[leg] * left
	var hip := _level(hips[leg]) + later
	for beside in [leg - 1, leg + 1]:
		if beside < 0 or beside >= _to.size() or beside / _pairs != leg / _pairs:
			continue
		# One that is on its way elsewhere by then leaves the room.
		if _moving and _is_down(beside) and _due(beside, places, paces, hips) < left:
			continue
		var root := _level(hips[beside]) + later
		var out := _level(_to[beside]) - root
		if out.length() < 0.01:
			continue
		var side := out.normalized().cross(Vector3.UP)
		side *= signf(_level(places[beside] - hips[beside]).cross(Vector3.UP).dot(_level(places[leg] - hips[beside])))
		for part in 2:
			var share := 1.0 if part == 1 else _knees[leg]
			var wide := _thick[leg][part] + _thick[beside][part] + LANDS_FREE
			var short := wide - (hip + (goal - hip) * share - root).dot(side)
			goal += side * maxf(short, 0.0) / share
	var off := goal - hip
	return hip + off.normalized() * maxf(off.length(), _near[leg] * CLEARS)


## How long a foot that stands is still where its leg reaches it, not too far out and not too far in under the
## body, nor too far round, whose hip goes on as it `goes` [s].
func _lasts(leg: int, goes: Vector3, hip: Vector3) -> float:
	var out := _level(_to[leg] - hip)
	var quick := maxf(goes.length(), 0.01)
	var along := out.dot(goes) / quick
	var aside := out.length_squared() - along * along
	var far := (_lengths[leg] * STRETCH) ** 2 - hip.y * hip.y - aside
	var left := maxf(along + sqrt(maxf(far, 0.0)), 0.0)
	var near := _near[leg] * _near[leg] - aside
	if near > 0.0 and along > 0.0:
		left = minf(left, maxf(along - sqrt(near), 0.0))
	return minf(left, maxf(_wedge(leg, out, -goes / quick).y, 0.0)) / quick


## Where every foot is at `clock`, a stand's own gestures `by` on top of it once it has settled.
func feet(clock: float, by := PackedVector3Array()) -> PackedVector3Array:
	var out := PackedVector3Array()
	var rests := not by.is_empty() and clock >= _rested
	if not is_finite(_rested):
		_joined.fill(false)
	for i in _to.size():
		var at := _to[i]
		if not _is_down(i):
			var way := minf(_through[i] + maxf(clock - _told, 0.0) * _rate[i], 1.0)
			at = _swing_point(i, way)
		if rests:
			_joined[i] = _joined[i] or by[i].length() < JOINS_IN
			at += by[i] if _joined[i] else Vector3.ZERO
		out.append(at)
	return out


func _swing_point(i: int, way: float) -> Vector3:
	var u := clampf((way - 0.06) / 0.84, 0.0, 1.0)
	var fast := smoothstep(1.2, 2.0, _rate[i] * _swing(i))
	var at := _over(i, lerpf(u * u * (3.0 - 2.0 * u), u, 0.4 * fast * (1.0 - u * u)))
	# Up at once, over, and down onto its place.
	at.y = _from[i].y * (1.0 - smoothstep(0.1, 1.0, way)) \
			+ maxf(_high[i] - _from[i].y, 0.0) * smoothstep(0.0, 0.38, way) * (1.0 - smoothstep(0.58, 1.0, way))
	return at


## Where a foot is over the ground `share` of its swing on. A wide sweep around its hip arcs outward
## instead of cutting straight past the hip.
func _over(leg: int, share: float) -> Vector3:
	var straight := _from[leg].lerp(_to[leg], share)
	if _hips.is_empty():
		return straight
	var lifted := _level(_from[leg] - _hips[leg])
	var lands := _level(_to[leg] - _hips[leg])
	var was := _sides[leg].signed_angle_to(lifted, Vector3.UP)
	var will := _sides[leg].signed_angle_to(lands, Vector3.UP)
	var round_it := smoothstep(CROSSED.x, CROSSED.y, absf(was)) if _back[leg] \
			else smoothstep(0.8, 1.5, absf(will - was))
	if round_it == 0.0:
		return straight
	var radius := lerpf(lifted.length(), lands.length(), share)
	if not _back[leg]:
		radius *= 1.0 - 0.16 * sin(PI * share)
	var out := _sides[leg].normalized().rotated(Vector3.UP, lerpf(was, will, share)) * radius
	return straight.lerp(_level(_hips[leg]) + out, round_it)


## How far the body goes over the feet that carry it. `keep` scales it down as a blow lands.
func lean(clock: float, keep := 1.0) -> Vector3:
	_leans = _leant.lerp(_leaning(feet(clock)), smoothstep(0.0, 0.15, clock - _seeded)) * keep
	return _leans


## The same while a clip takes the feet over, which are `at` now.
func lean_out(at: PackedVector3Array, through: float, keep := 1.0) -> Vector3:
	_leans = _leant.lerp(_leaning(at), smoothstep(0.0, 0.3, through)) * (1.0 - smoothstep(0.3, 1.0, through)) * keep
	return _leans


func _leaning(at: PackedVector3Array) -> Vector3:
	var middle := Vector3.ZERO
	var carried := Vector3.ZERO
	var load := 0.0
	for i in at.size():
		var bears := 1.0 - clampf(at[i].y / (LIFT * _lengths[i]), 0.0, 1.0)
		middle += _level(at[i]) / at.size()
		carried += _level(at[i]) * bears
		load += bears
	if load < 0.5:
		return Vector3.ZERO
	# At a run it goes on over them before it could.
	var share := clampf((stands / (stands + swings) - 0.5) / (ROWS - 0.5), 0.0, 1.0) if _moving else 1.0
	return (carried / load - middle) * LEANS * share


## A clip takes the feet over from where they are drawn now, for `span` from `clock` on: one in the air does not
## stop dead but coasts on, no further than where it was coming down: past that it would pull the body along, and that
## the feet that stand. Without a clock they stop.
func hand_over(at: PackedVector3Array, clock := -1.0, span := 0.0) -> void:
	_left = at.duplicate()
	_leant = _leans
	_hands = span
	_swung.resize(at.size())
	_swung.fill(Vector3.ZERO)
	_coasts.resize(at.size())
	_coasts.fill(0.0)
	_held.clear()
	for foot in at:
		_held.append(foot.y)
	if clock < 0.0 or span <= 0.0 or _to.size() != at.size():
		return
	for i in at.size():
		if _is_down(i) or at[i].y <= 0.004:
			continue
		var way := minf(_through[i] + maxf(clock - _told, 0.0) * _rate[i], 1.0)
		var swings_at := _swing_point(i, way)
		# A clip that the body turned in may have it elsewhere than its step round.
		if at[i].distance_to(swings_at) > JOINS_IN:
			continue
		_held[i] = 0.0
		var goes := (_swing_point(i, minf(way + TICK * _rate[i], 1.0)) - swings_at) / TICK
		var quick := _level(goes).length()
		if quick < 0.001:
			continue
		_swung[i] = Vector3(goes.x, maxf(goes.y, 0.0), goes.z)
		_coasts[i] = minf(FIRST * span, _level(_to[i] - at[i]).length() / (COASTS * quick))


## Whether a clip is still taking them over.
func is_handing() -> bool:
	return not _left.is_empty()


## How high the last clip had `leg` when this one took it over, 0 for one that was in its swing.
func left_height(leg: int) -> float:
	return _held[leg] if leg < _held.size() else 0.0


## Where every foot is `through` (0..1) the way from there to where the clip has it, `to`: those in the air and
## the group of the most of them first, then the others. Empty once the clip has them all.
func handed(to: PackedVector3Array, through: float) -> PackedVector3Array:
	if _left.is_empty() or through >= 1.0:
		_left.clear()
		_leans = Vector3.ZERO
		return PackedVector3Array()
	var airs := [0, 0]
	for i in _left.size():
		airs[group(i)] += int(_left[i].y > 0.004)
	var first := 0 if airs[0] >= airs[1] else 1
	var out := PackedVector3Array()
	for i in _left.size():
		var goes := group(i) == first or _left[i].y > 0.004
		var way := clampf(through / FIRST if goes else (through - 0.22) / 0.65, 0.0, 1.0)
		var at := _left[i].lerp(to[i], smoothstep(0.0, 1.0, way))
		# Out and back again counts as way it goes over the ground.
		var far := _level(to[i] - _left[i]).length() + 2.0 * COASTS * _coasts[i] * _level(_swung[i]).length()
		at.y += minf(LIFT * _lengths[i], 0.65 * far) * sin(PI * way)
		if _coasts[i] > 0.0:
			var on := minf(through * _hands / _coasts[i], 1.0)
			at += _swung[i] * _coasts[i] * on * (1.0 - on) ** 4
		out.append(at)
	return out
