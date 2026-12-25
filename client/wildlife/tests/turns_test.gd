extends SceneTree
## The trial of turns.gd (#265), on bodies of its own, of one doing and of many, that say where they are still and that do not: every animal does all it can do,
## each in an order of its own, the same for everyone who asks; nothing jumps as one doing follows another; it moves as quickly as in its file and is longer or
## shorter only where it is still; what is quick keeps its size and its speed; and neighbours do not begin with the same in the same frame, whether they come
## down together or stand there as we come. The kinds of the list are judged by ``just wildlife check``, not here.

const Turns := preload("res://wildlife/tests/turns.gd")
const FRAME := 1.0 / 30.0
## So many come down together, or come into view together.
const FLOCK := 12

var _wrong: Array[String] = []


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	var seen := 0
	for count: int in [1, 2, 3, 5, 8]:
		for still: bool in [false, true]:
			for seed_ in 2:
				var made := _specimen(count, still, seed_)
				var called := "%d doings%s, no. %d" % [count, " that say where they are still" if still else "", seed_]
				_check(called, made[0])
				_neighbours(called, made[0])
				_sized(called, made[0], made[1])
				if still:
					_uneven(called, made[0])
				seen += 1
	for line in _wrong:
		push_error(line)
	if _wrong.is_empty():
		print("turns: %d bodies" % seen)
		print("GOCCHA_TEST_OK")
	quit(0 if _wrong.is_empty() else 1)


func _expect(right: bool, what: String) -> void:
	if not right and what not in _wrong:
		_wrong.append(what)


## [What the list would say of its ``rest``, and the motion]: every doing is a few throws of the head, there and back in two to nine frames, with a
## stillness before each; in every other body the first begins with the doing itself, as in what waits before it does anything. It breathes all the while, as the list lets it, and that is in no track that is looked at here.
static func _specimen(count: int, still: bool, seed_: int) -> Array:
	var chance := RandomNumberGenerator.new()
	chance.seed = 100 * count + seed_
	var turned := [0.0]
	var cuts := []
	var holds := []
	for doing in count:
		cuts.append((turned.size() - 1) * FRAME)
		if seed_ % 2 == 0:
			turned.append(0.0)
		for throw in chance.randi_range(1, 4):
			var from := (turned.size() - 1) * FRAME
			for i in chance.randi_range(12, 40):
				turned.append(0.0)
			holds.append([from, (turned.size() - 1) * FRAME])
			var out := chance.randi_range(1, 5)
			var far := chance.randf_range(-1.2, 1.2)
			for i in range(1, out + 1):
				turned.append(far * i / out)
			var back := chance.randi_range(1, 4)
			for i in range(1, back + 1):
				turned.append(far * (back - i) / back)
		turned.append(0.0)
	var rest := Animation.new()
	rest.length = (turned.size() - 1) * FRAME
	for type: int in [Animation.TYPE_ROTATION_3D, Animation.TYPE_POSITION_3D]:
		var track := rest.add_track(type)
		for i in turned.size():
			if type == Animation.TYPE_ROTATION_3D:
				rest.rotation_track_insert_key(track, i * FRAME, Quaternion(Vector3.RIGHT, turned[i]))
			else:
				rest.position_track_insert_key(track, i * FRAME, Vector3.UP * 0.1 * turned[i])
	var motion := {"seconds": rest.length, "cuts": cuts}
	if still:
		motion.holds = holds
	return [motion, rest]


func _check(called: String, motion: Dictionary) -> void:
	var cuts: Array = motion.cuts
	var whole := float(motion.seconds)
	var orders := {}
	for who in 24:
		var line: Array[int] = []
		for round_ in 6:
			var order := Turns.order(cuts.size(), who, round_)
			var sorted := order.duplicate()
			sorted.sort()
			_expect(sorted == range(cuts.size()), "%s: %s leaves out a doing" % [called, order])
			line.append_array(order)
		orders[line] = true
		for i in line.size() - 1:
			_expect(cuts.size() < 3 or line[i] != line[i + 1], "%s: %d does %d twice in a row" % [called, who, line[i]])
	_expect(cuts.size() < 3 or orders.size() >= 20, "%s: 24 animals have only %d orders" % [called, orders.size()])
	# And that is the order in which they are seen.
	var poses := roundi(whole / FRAME)
	for who in 6:
		for round_ in 6:
			var shown: Array[int] = []
			for i in poses:
				var doing := Turns.doing(motion, Turns.at(motion, who, Turns.waits(who) + (round_ * poses + i) * FRAME))
				if shown.is_empty() or shown[-1] != doing:
					shown.append(doing)
			_expect(shown == Turns.order(cuts.size(), who, round_), "%s: %d is seen to do %s in round %d, and not %s" % [called, who, shown, round_, Turns.order(cuts.size(), who, round_)])
	# It goes on as time does; but for where it is still, and where one doing gives way to another, which is from cut to cut.
	var ends: Array = cuts.slice(1) + [whole]
	var holds: Array = motion.get("holds", [])
	for who: int in [5, 6, 7]:
		var before := Turns.at(motion, who, 0.0)
		_expect(cuts.any(func(cut: float) -> bool: return absf(before - cut) < 0.001), "%s: does not begin with a doing" % called)
		var off := [0.0, 0.0]
		for i in range(1, roundi((3.0 * whole + Turns.WAITS) / FRAME)):
			var now := Turns.at(motion, who, i * FRAME)
			if now < before or now > before + 0.5:
				_expect(cuts.any(func(cut: float) -> bool: return now >= cut and now - cut < 5.0 * FRAME), "%s: jumps into the middle of a doing at %.2f" % [called, now])
				_expect(ends.any(func(end: float) -> bool: return end >= before and end - before < 5.0 * FRAME), "%s: leaves a doing in its middle at %.2f" % [called, before])
			elif i * FRAME > Turns.WAITS and not holds.any(func(hold: Array) -> bool: return now >= hold[0] and before <= hold[1]):
				if absf(now - before - FRAME) > absf(off[0]):
					off = [now - before - FRAME, now]
			before = now
		_expect(absf(off[0]) < 0.001, "%s: goes %.3f s in a frame at %.2f, where its file goes %.3f" % [called, FRAME + off[0], off[1], FRAME])
	_expect(Turns.at(motion, 5, 7.3) == Turns.at(motion, 5, 7.3), "%s: is not the same for all" % called)


## Every stillness is longer and shorter from one round of an animal to its next, and from one animal to another in the same round. Only one that is the
## only one of its body is as long as in the file, for a round is.
func _uneven(called: String, motion: Dictionary) -> void:
	const ROUNDS := 6
	const ANIMALS := 6
	if motion.holds.size() == 1:
		return
	var poses := roundi(float(motion.seconds) / FRAME)
	# By stillness, then by animal: how long it is in each round [frames].
	var long := []
	for hold: Array in motion.holds:
		long.append([])
	for who in ANIMALS:
		for one: Array in long:
			one.append([])
			one[-1].resize(ROUNDS)
			one[-1].fill(0)
		for i in ROUNDS * poses:
			var now := Turns.at(motion, who, Turns.waits(who) + i * FRAME)
			for k in long.size():
				if now >= motion.holds[k][0] - 1e-3 and now < motion.holds[k][1] - 1e-3:
					long[k][who][i / poses] += 1
	for k in long.size():
		var file: float = (motion.holds[k][1] - motion.holds[k][0]) / FRAME
		for one in ANIMALS:
			_expect(_spread(long[k][one], file), "%s: %d is still for as long every round, at %.2f: %s of %d frames" % [called, one, motion.holds[k][0], long[k][one], file])
		for round_ in ROUNDS:
			var all: Array = long[k].map(func(rounds: Array) -> int: return rounds[round_])
			_expect(_spread(all, file), "%s: all are still for as long in round %d, at %.2f: %s of %d frames" % [called, round_, motion.holds[k][0], all, file])


## Whole frames alone make a difference of two.
static func _spread(long: Array, file: float) -> bool:
	return long.max() - long.min() > maxf(2.0, 0.1 * file)


## A flock whose animals are counted by whoever puts them there. As it comes down none of them begins with the same in the same frame as another. Nor does
## anything after that fall together more than now and then: how often is told.
func _neighbours(called: String, motion: Dictionary) -> void:
	for first: int in [0, 203, 123456]:
		var began := {}
		var stands := {}
		for who in range(first, first + FLOCK):
			var i := 0
			while Turns.at(motion, who, i * FRAME) == Turns.at(motion, who, 0.0):
				i += 1
			var words := [i, Turns.order(motion.cuts.size(), who, 0)[0]]
			_expect(words not in began, "%s: two that come down together begin with the same in the same frame" % called)
			began[words] = true
			var frame := roundi(Turns.stood(who) / FRAME)
			_expect(frame not in stands, "%s: two that are there already stand there as long" % called)
			stands[frame] = true


## Every joint goes as far and as quickly in every doing, as it is played, as in the file. What is there and back in three or four poses is
## smaller and slower at once where it is asked for between them.
func _sized(called: String, motion: Dictionary, rest: Animation) -> void:
	var poses := roundi(float(motion.seconds) / FRAME)
	var should := _reached(rest, range(poses).map(func(i: int) -> float: return i * FRAME), motion)
	for who: int in [203, 204]:
		# As it is asked for thirty times a second by who saw it come to a stand, and by who comes when it stands there already: a whole round of its own is in both.
		for from: float in [0.0, Turns.stood(who)]:
			var is_ := _reached(rest, range(2 * poses + roundi(Turns.WAITS / FRAME)).map(func(i: int) -> float: return Turns.at(motion, who, from + i * FRAME)), motion)
			for which in motion.cuts.size():
				for track in rest.get_track_count():
					for k in 2:
						_expect(absf(is_[which][track][k] / should[which][track][k] - 1.0) < 0.02, "%s: %s of track %d in its %d. doing is %.2f of what it is in its file" % [called, ["the way", "the speed"][k], track, which, is_[which][track][k] / should[which][track][k]])


## Of every doing and every track: how far it goes from the pose it waits in, and how far in one frame at the most [radians or m].
static func _reached(rest: Animation, moments: Array, motion: Dictionary) -> Array:
	var out := []
	for which in motion.cuts.size():
		out.append({})
	for track in rest.get_track_count():
		var turns := rest.track_get_type(track) == Animation.TYPE_ROTATION_3D
		var waits: Variant = rest.rotation_track_interpolate(track, 0.0) if turns else rest.position_track_interpolate(track, 0.0)
		var before: Variant = null
		var was := -1
		for doing in out:
			doing[track] = [0.0, 0.0]
		for now: float in moments:
			var pose: Variant = rest.rotation_track_interpolate(track, now) if turns else rest.position_track_interpolate(track, now)
			var which := Turns.doing(motion, now)
			var most: Array = out[which][track]
			most[0] = maxf(most[0], waits.angle_to(pose) if turns else waits.distance_to(pose))
			if which == was:
				most[1] = maxf(most[1], before.angle_to(pose) if turns else before.distance_to(pose))
			before = pose
			was = which
	return out
