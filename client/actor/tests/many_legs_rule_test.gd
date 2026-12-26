extends SceneTree
## The rule by which bodies on many legs walk (many_legs.gd), by itself: over made-up bodies of six to ten legs
## of any length and spacing, at any pace, way and turn, with stops between. And that the iron beetle's walk,
## which main has as a clip, is what the rule makes of the beetle's legs.

const ManyLegs := preload("res://actor/many_legs.gd")
const Body := preload("res://actor/tests/many_legs_body.gd")
const TICK := 1.0 / 64.0
const BODIES := 48
## As fast as a body goes over the ground, of the paces at which its legs still swing at their own time.
const FASTEST := 1.35
## A foot is dragged if, before one beside it that lifts now is down again, it would be this far out of its leg,
## of it, or so near under its hip, of how far off it stands at rest, or so little further from it than its leg
## folds up, of the leg, or so far round it from straight aside [rad].
const PULLED := 0.95
const PRESSED := 0.47
const FOLDED := 0.17
const ROUND := 1.1
## How fast a body gets to its pace and off it [m/s2].
const QUICK := 12.0
## The longest that tarantulas were seen to stand at a walk, of the cycle: a crawl is slower (many_legs.gd).
const CRAWLS := 0.68
## How far the beetle's stride and duty may be from its clip's, of them.
const LIKE := 0.25
const DUTY := 0.60
## Of the feet in the air at once, how many are of the same tripod at least: legs that lift by chance have 0.7.
const TRIPOD := 0.85


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	for check: Callable in [_any_body_keeps_to_the_rule, _the_slower_the_longer_a_foot_stands, _the_beetle_walks_as_it_did, _a_foot_a_clip_moves_goes_over_the_ground]:
		var failure: String = check.call()
		if failure != "":
			push_error("%s: %s" % [check.get_method(), failure])
			quit(1)
			return
	print("GOCCHA_TEST_OK")
	quit()


## Hips, knees, feet and lengths of a body with legs `long`, stood wide by `wide`, front to back.
static func made(chance: RandomNumberGenerator) -> Dictionary:
	var pairs := chance.randi_range(3, 5)
	var long := chance.randf_range(0.3, 1.0)
	var high := long * chance.randf_range(0.18, 0.4)
	var out := {"hips": PackedVector3Array(), "knees": PackedVector3Array(), "feet": PackedVector3Array(),
		"lengths": PackedFloat32Array(), "thick": PackedVector2Array(), "pairs": pairs}
	var apart := long * chance.randf_range(0.18, 0.3)
	var splay := chance.randf_range(0.3, 0.9)
	var stands := long * chance.randf_range(0.45, 0.62)
	for side: float in [1.0, -1.0]:
		for i in pairs:
			var ahead := (0.5 * (pairs - 1) - i)
			var hip := Vector3(side * long * 0.2, high, ahead * apart)
			var way := Vector3(side, 0.0, 0.0).rotated(Vector3.UP, -side * splay * ahead / (0.5 * (pairs - 1)))
			out.hips.append(hip)
			out.feet.append(Vector3(hip.x, 0.0, hip.z) + way * stands)
			out.knees.append(hip + way * stands * 0.62 + Vector3.UP * long * 0.2)
			out.lengths.append(long)
			out.thick.append(Vector2(0.04, 0.035) * long)
	return out


static func _level(way: Vector3) -> float:
	return Vector2(way.x, way.z).length()


static func _heading(way: Vector3) -> float:
	return atan2(way.x, way.z)


static func _legs(body: Dictionary, own := 0) -> ManyLegs:
	return ManyLegs.new(body.hips, body.knees, body.feet, body.lengths, body.thick, own)


## A foot on the ground does not move and is asked for no more than its leg has; two beside each other, or more
## than half of all, are up only where one would have been dragged along; a foot in the air comes down again;
## and once the body stands all come home.
func _any_body_keeps_to_the_rule() -> String:
	var chance := RandomNumberGenerator.new()
	chance.seed = 423
	var most := 0.0
	var both := 0
	var ticks := 0
	for each in BODIES:
		var body := made(chance)
		var legs := _legs(body, each)
		var at := Transform3D.IDENTITY
		var last := PackedVector3Array()
		var tick := 0
		var up_for := PackedInt32Array()
		up_for.resize(body.feet.size())
		# Which feet would have been dragged had they not lifted.
		var dragged: Array[bool] = []
		dragged.resize(body.feet.size())
		var goes := Vector3.ZERO
		for part in 14:
			var stands := part % 4 == 3 or part == 13
			var pace: float = 0.0 if stands else chance.randf_range(0.08, 1.0) * FASTEST * body.lengths[0] * 2.4
			var way := chance.randf_range(-PI, PI) if part % 2 == 1 else 0.0
			var turn := 0.0 if stands or part % 3 > 0 else chance.randf_range(-2.0, 2.0)
			for i in 90:
				goes = goes.move_toward(Vector3(sin(way), 0.0, cos(way)) * pace, QUICK * TICK)
				at.basis = at.basis.rotated(Vector3.UP, turn * TICK)
				at.origin += at.basis * goes * TICK
				legs.walk(tick * TICK, at * (body.feet as PackedVector3Array), at * (body.hips as PackedVector3Array), at.basis.get_euler().y)
				var feet := legs.feet(tick * TICK)
				var says := "body %d (%d legs), part %d at %.2f m/s, tick %d" % [each, feet.size(), part, pace, tick]
				var up := 0
				for leg in feet.size():
					var high := feet[leg].y > 0.0
					var hip: Vector3 = at * body.hips[leg]
					if high and up_for[leg] == 0 and not last.is_empty():
						dragged[leg] = false
						for ahead: float in [0.0, ManyLegs.LEAST_SWING]:
							var out := last[leg] - hip - at.basis * goes * ahead
							var rests: Vector3 = body.feet[leg] - body.hips[leg]
							var aside: Vector3 = body.hips[leg] - body.hips[(leg + int(body.pairs)) % feet.size()]
							dragged[leg] = dragged[leg] or out.length() > PULLED * float(body.lengths[leg]) \
									or _level(out) < PRESSED * _level(rests) \
									or absf(angle_difference(_heading(at.basis * aside), _heading(out))) > ROUND \
									or out.length() < FOLDED * float(body.lengths[leg]) \
									+ absf(body.hips[leg].distance_to(body.knees[leg]) - body.knees[leg].distance_to(body.feet[leg]))
					up += int(high and not dragged[leg])
					up_for[leg] = up_for[leg] + 1 if high else 0
					if up_for[leg] > 32:
						return "%s: foot %d stays in the air" % [says, leg]
					if high and leg % body.pairs > 0 and feet[leg - 1].y > 0.0:
						both += 1
						if not (dragged[leg] or dragged[leg - 1]):
							return "%s: feet %d and %d beside each other are both up" % [says, leg - 1, leg]
					if high:
						continue
					if not last.is_empty() and last[leg].y <= 0.0 and feet[leg].distance_to(last[leg]) > 0.0001:
						return "%s: foot %d slides %.4f m" % [says, leg, feet[leg].distance_to(last[leg])]
					var asked: float = hip.distance_to(feet[leg]) / float(body.lengths[leg])
					most = maxf(most, asked)
					if asked > 1.0:
						return "%s: foot %d is %.2f of its leg from the hip" % [says, leg, asked]
				if up > body.pairs + 1:
					return "%s: %d feet are up" % [says, up]
				last = feet
				tick += 1
				ticks += 1
			if stands:
				for leg in last.size():
					var home: Vector3 = at * body.feet[leg]
					if last[leg].distance_to(home) > ManyLegs.NEAR + 0.0001:
						return "body %d, part %d: foot %d is left %.3f m off its place" % [each, part, leg, last[leg].distance_to(home)]
	print("made-up bodies: a foot that stands is asked for %.2f of its leg at most, two beside each other are up in %d of %d ticks" % [
		most, both, ticks])
	return "two beside each other are up in %d of %d ticks" % [both, ticks] if both > ticks / 100 else ""


## From where it takes whole steps to a run a foot stands for less and less of its cycle, a stride gets longer and quicker, and
## the lifts of a side go from one after the other to every second foot at once.
func _the_slower_the_longer_a_foot_stands() -> String:
	var chance := RandomNumberGenerator.new()
	chance.seed = 61
	for each in BODIES:
		var body := made(chance)
		var before := {}
		for i in 13:
			# The last is a run no legs of this length keep up with at their own time.
			var pace := lerpf(ManyLegs.STEPS, FASTEST * body.lengths[0] * 2.4, minf(i / 11.0, 1.0)) * (2.0 if i == 12 else 1.0)
			var legs := _legs(body, each)
			for tick in 200:
				var at := Transform3D(Basis.IDENTITY, Vector3(0.0, 0.0, tick * pace * TICK))
				legs.walk(tick * TICK, at * (body.feet as PackedVector3Array), at * (body.hips as PackedVector3Array), at.basis.get_euler().y)
			var cycle: float = legs.stands + legs.swings
			var now := {"duty": legs.stands / cycle, "stride": pace * cycle, "cadence": 1.0 / cycle, "lag": legs.lag}
			if not before.is_empty():
				if now.duty > before.duty + 0.001 or now.lag < before.lag - 0.001:
					return "body %d: from one pace to %.2f m/s it goes from %s to %s" % [each, pace, before, now]
				if now.duty > 0.501 and (now.stride < before.stride or now.cadence < before.cadence):
					return "body %d: from one pace to %.2f m/s it goes from %s to %s" % [each, pace, before, now]
			# For legs this long the first pace is a crawl.
			elif body.lengths[0] > 0.6 and (now.duty < CRAWLS or now.lag > 0.45):
				return "body %d crawls at %.2f m/s with %s" % [each, pace, now]
			before = now
		if absf(before.lag - 0.5) > 0.03:
			return "body %d runs with a lag of %.2f" % [each, before.lag]
	return ""


## At the pace the world has it go the rule gives the beetle the tripod, the stride and the duty of its clip.
func _the_beetle_walks_as_it_did() -> String:
	var body := Body.new(root, "iron_beetle")
	var row: Dictionary = body.figure._row
	var pace := 1.3
	var rows := body.ticks([["idle", 30], ["move", 260, pace]])
	var ups := PackedInt32Array()
	ups.resize(6)
	var lifts := 0
	var wrong := 0
	var together := 0
	var all := 0
	var was: Array[bool] = []
	was.resize(6)
	for tick in rows.size():
		body.show(rows[tick], tick)
		if tick < 90:
			continue
		var soles := body.soles()
		var groups := [0, 0]
		for leg in 6:
			var up := soles[leg].y > 0.004
			ups[leg] += int(up)
			lifts += int(up and not was[leg])
			was[leg] = up
			groups[(leg / 3 + leg % 3) % 2] += int(up)
		wrong += int(groups[0] + groups[1] > 3)
		together += maxi(groups[0], groups[1])
		all += groups[0] + groups[1]
	var duty := 1.0 - float(ups[0] + ups[1] + ups[2] + ups[3] + ups[4] + ups[5]) / (6.0 * (rows.size() - 90))
	var stride := 6.0 * pace * (rows.size() - 90) * TICK / lifts
	print("the beetle at %.1f m/s: stride %.3f m (its clip %.3f), duty %.2f (its clip %.2f), %.2f of the feet in the air are of one tripod and fewer than three feet down in %d of %d ticks" % [
		pace, stride, row.move_stride_m, duty, DUTY, float(together) / all, wrong, rows.size() - 90])
	body.free_it()
	if absf(stride / float(row.move_stride_m) - 1.0) > LIKE or absf(duty / DUTY - 1.0) > LIKE:
		return "it takes strides of %.3f m at a duty of %.2f" % [stride, duty]
	if together < all * TRIPOD:
		return "only %.2f of the feet in the air are of one tripod" % (float(together) / all)
	return "fewer than three feet carry it in %d ticks" % wrong if wrong > (rows.size() - 90) / 12 else ""


## A foot that a clip has stand elsewhere goes there in an arc half as high as it goes far, or as high as a step.
func _a_foot_a_clip_moves_goes_over_the_ground() -> String:
	var chance := RandomNumberGenerator.new()
	chance.seed = 423
	for each in BODIES:
		var body := made(chance)
		var legs := _legs(body, each)
		var from: PackedVector3Array = body.feet
		var to := PackedVector3Array()
		for foot in from:
			to.append(foot + Vector3(chance.randf_range(0.0, 0.3) * body.lengths[0], 0.0, 0.0).rotated(Vector3.UP, chance.randf_range(-PI, PI)))
		legs.hand_over(from)
		var high := PackedFloat32Array()
		high.resize(from.size())
		for step in 64:
			var now: PackedVector3Array = legs.handed(to, step / 64.0)
			for i in now.size():
				high[i] = maxf(high[i], now[i].y)
		for i in from.size():
			var asked := minf(0.5 * _level(to[i] - from[i]), 0.95 * ManyLegs.LIFT * body.lengths[i])
			if high[i] < asked:
				return "a foot that goes %.3f m is raised %.3f m" % [_level(to[i] - from[i]), high[i]]
	return ""
