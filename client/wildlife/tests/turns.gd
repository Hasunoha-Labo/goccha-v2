extends RefCounted
## A trial for whoever shows creatures (#140), not part of the game: what one of them does next while it
## stands. Its ``rest`` is several doings one after another (``cuts`` in the list), and every doing begins and ends in the
## same pose. So they may follow each other in any order: this gives each animal an order of its own, and a new one
## every time it is through with all of them. Where the list says when a doing is still (``holds``), no two times are the same either: each
## stillness is shorter or longer than in the file, the breath in it slower or quicker, and between them it moves as quickly as ever.
## All of it comes from nothing but who it is and how long it has stood. Everyone who sees the
## same animal then sees it do the same, and nothing of it is kept, sent or asked by a rule.

## How unlike each other the stillnesses are. They are as unlike in animals: many short and a few long (log-normal: Tolkamp & Kyriazakis 1999, Anim. Behav. 57:807).
const UNEVEN := 0.6
## The poses of a file are so many a second. Every doing and every stillness begins on one, for between two of them a shake or a peck, which is there and back
## in three or four, is seen only half as large.
const POSES := 30
## Who comes to a stand waits up to so long before it does anything [s], so that a flock that comes down at once does not begin at once.
const WAITS := 1.5
## Who is there when we come has stood for some part of so long already [s].
const LATELY := 120.0


## Where in ``rest`` an animal is that came to a stand ``since`` seconds ago. ``motion`` is the list's row of it.
static func at(motion: Dictionary, who: int, since: float) -> float:
	# A hair late, or what is asked for as a pose begins would now and then get the one before.
	since = maxf(0.0, since - waits(who)) + 1e-5
	var long := _whole(float(motion.seconds))
	var round_ := floori(since / long)
	var left := since - round_ * long
	var last := 0.0
	for piece: Array in _pieces(motion, who, round_):
		if left < piece[0]:
			return lerpf(piece[1], piece[2], left / piece[0])
		left -= piece[0]
		last = piece[1]
	return last


## How long it stands before it begins with anything.
static func waits(who: int) -> float:
	return _whole(WAITS * _apart(who))


## How long one has stood that is there already as it comes into view. Neighbours are far apart in it if whoever puts them there counts them.
static func stood(who: int) -> float:
	return _whole(LATELY * _apart(who))


## Which doing a moment of ``rest`` belongs to.
static func doing(motion: Dictionary, now: float) -> int:
	return maxi(0, (motion.cuts as Array).rfind_custom(func(cut: float) -> bool: return cut <= now + 1e-6))


## Its doings in the order of this round. None follows itself where there are three and more.
static func order(count: int, who: int, round_: int) -> Array[int]:
	var out := _shuffled(count, who, round_)
	if count > 2 and round_ > 0 and _shuffled(count, who, round_ - 1)[-1] == out[0]:
		var first := out[0]
		out[0] = out[1]
		out[1] = first
	return out


## A round, as long as the file: [how long, from, to in ``rest``] one after another.
static func _pieces(motion: Dictionary, who: int, round_: int) -> Array:
	var cuts: Array = motion.get("cuts", [0.0])
	var out := []
	var still: Array[Array] = []
	var had := 0.0
	var made := 0.0
	for i in order(cuts.size(), who, round_):
		var now := float(cuts[i])
		var end := float(cuts[i + 1]) if i + 1 < cuts.size() else float(motion.seconds)
		for hold: Array in motion.get("holds", []).filter(func(one: Array) -> bool: return one[0] >= now and one[1] <= end) + [[end, end]]:
			if hold[0] > now:
				out.append([hold[0] - now, now, hold[0]])
			if hold[1] > hold[0]:
				var long: float = (hold[1] - hold[0]) * about_one([who, round_, hold[0]])
				out.append([long, hold[0], hold[1]])
				still.append(out[-1])
				had += hold[1] - hold[0]
				made += long
			now = hold[1]
	var passed := 0.0
	for piece in still:
		var before := _whole(passed)
		passed += piece[0] * had / made
		piece[0] = _whole(passed) - before
	return out


static func _whole(seconds: float) -> float:
	return roundf(seconds * POSES) / POSES


## Between 0 and 1, and for every number far from what the numbers next to it get (steps of the golden section).
static func _apart(who: int) -> float:
	return fposmod(who * 0.6180339887498949, 1.0)


static func _shuffled(count: int, who: int, round_: int) -> Array[int]:
	var out: Array[int] = []
	out.assign(range(count))
	for i in range(count - 1, 0, -1):
		var other: int = absi(hash([who, round_, i])) % (i + 1)
		var kept := out[i]
		out[i] = out[other]
		out[other] = kept
	return out


## The same number for the same words, evenly between 0 and 1.
static func chance(words: Array) -> float:
	return float(hash(words) & 0xffffffff) / 4294967296.0


## About 1, never 0, now and then several times that.
static func about_one(words: Array) -> float:
	var far := sqrt(-2.0 * log(maxf(1e-6, chance(words + [1])))) * cos(TAU * chance(words + [2]))
	return exp(UNEVEN * clampf(far, -2.0, 2.0))
