extends SceneTree
## How a felled body comes down (fall_body.gd), for the hero and the cave bat: the way the blow
## drove it, near where it stood, on the ground and clear of what stands about, the same at every
## frame rate and at rest in time. What it looks like is read off the drawn points themselves.

const Figure := preload("res://actor/protagonist_figure.gd")
const Creature := preload("res://actor/creature_figure.gd")
const RigPose := preload("res://actor/rig_pose.gd")
const Kit := preload("res://explore/v1_look/kit.gd")
const Probe := preload("res://actor/tests/body_probe.gd")
const Shape := preload("res://actor/fall_shape.gd")
const Blow := preload("res://actor/fall_blow.gd")
const Ground := preload("res://actor/fall_ground.gd")
const Fall := preload("res://actor/fall_body.gd")
const Run := preload("res://actor/fall_run.gd")

const SIDES: Array[Vector3] = [Vector3.FORWARD, Vector3.BACK, Vector3.LEFT, Vector3.RIGHT]
const SPOT := Vector3(100.5, 3.0, 40.5)
## Where blows are aimed at each body [m], as the combat view has it.
const CHEST := {"hero": 0.95, "bat": 0.594}
## A drawn point may be this far in the ground or a wall, and the lowest this far off the ground [m].
const SUNK := 0.005
const AFLOAT := 0.01
## No part of a body, nor what it holds, goes up by more than the first in a step, or aside by more
## than the second [m].
const LEAP := 0.03
const THROWN := 0.12
## Boxes stand for the body against walls, so it is held off them less closely than the ground.
const IN_WALL := 0.05
## No drawn point of a body that lies is higher than this [m].
const LYING := {"hero": 0.65, "bat": 0.3}
## Two of a flock felled on one spot lie at least this far apart [m].
const FLOCK_APART := 0.17
const SAME := 0.00001

var cases := 0
var bodies := {}


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	bodies = {"hero": Figure.new(), "bat": Creature.new("cave_bat", 1)}
	bodies.hero.auto_advance = false
	for body: Node3D in bodies.values():
		root.add_child(body)
	bodies.bat.present(Vector3.ZERO, {"heading": 0.0, "phase": "idle", "phase_start_tick": 0}, 0.0, 1.0, 0.0)
	var checks: Array[Callable] = [
		_the_shape_has_weight_and_boxes,
		_a_blow_is_read_at_its_fastest,
		_a_blow_lands_on_the_near_side,
		_ground_has_the_drawn_height,
		_it_goes_the_way_it_was_struck_and_lies_down,
		_every_frame_rate_shows_the_same,
		_it_is_at_rest_by_the_end,
		_what_still_shakes_at_the_end_is_stilled,
		_the_hardest_blow_keeps_it_near,
		_a_wall_stops_it,
		_one_wedged_in_a_wall_is_not_thrown,
		_shut_in_it_stays_in_its_cell,
		_what_is_learned_later_moves_nothing,
		_it_lies_on_a_slope,
		_what_bounds_a_slope_throws_nothing,
		_a_corner_of_rock_throws_nobody,
		_a_flock_lies_apart,
		_the_worker_shows_what_one_thread_does,
		_a_run_may_be_dropped_at_any_time,
		_the_stance_passes_into_the_fall,
	]
	for check in checks:
		var failure: String = check.call()
		cases += 1
		if failure != "":
			push_error("%s: %s" % [check.get_method(), failure])
			quit(1)
			return
	for body: Node3D in bodies.values():
		body.free()
	print("fall checks ran: %d" % cases)
	print("GOCCHA_TEST_OK")
	quit()


func _skeleton(who: String) -> Skeleton3D:
	return bodies[who].skeleton() if who == "hero" else bodies[who].skeleton


func _stand(who: String) -> Transform3D:
	return RigPose.transform_under(_skeleton(who), bodies[who])


## A blow that drives a body `way`, level, at the height blows are aimed.
func _blow(who: String, way: Vector3, force := 1.0) -> Blow:
	var blow := Blow.new()
	blow.motion = way
	blow.toward = way
	blow.at = Vector3.UP * CHEST[who] - way * 0.15
	blow.force = force
	return blow


static func _open(_cell: Vector2i) -> Dictionary:
	return {"corners": Vector4.ONE * SPOT.y, "solid": false, "boxes": [] as Array[AABB]}


## Everything solid from `at` metres past the spot on, the way `way` goes.
static func _walled(way: Vector3, at: float) -> Callable:
	return func(cell: Vector2i) -> Dictionary:
		var known := _open(cell)
		if cell == Vector2i(floori(SPOT.x), floori(SPOT.z)):
			known.boxes.append(AABB(SPOT + way * (at + 5.0) - Vector3(5.0, 0.0, 5.0), Vector3(10.0, 3.0, 10.0)))
		return known


func _fall(who: String, blow: Blow, read := _open, spread := Vector3(0.0, Fall.ROOM, 0.0)) -> Fall:
	return Fall.new(_skeleton(who), _stand(who), blow, Ground.new(SPOT, read), spread)


static func _captured(skeleton: Skeleton3D) -> Dictionary:
	var pose := {"pos": PackedVector3Array(), "rot": [] as Array[Quaternion]}
	for bone in skeleton.get_bone_count():
		pose.pos.append(skeleton.get_bone_pose_position(bone))
		pose.rot.append(skeleton.get_bone_pose_rotation(bone))
	return pose


## The drawn points of the body in `pose`, from its spot.
func _drawn(who: String, fall: Fall, pose: Fall.Pose) -> PackedVector3Array:
	var skeleton := _skeleton(who)
	var held := fall.shown(_captured(skeleton), _stand(who))
	fall.put(skeleton, pose)
	var points := Probe.points(skeleton)
	fall.put(skeleton, held)
	return points


static func _differ(one: Fall.Pose, other: Fall.Pose) -> float:
	var most := 0.0
	for slot in one.turns.size():
		most = maxf(most, one.places[slot].distance_to(other.places[slot]))
		most = maxf(most, 1.0 - absf(one.turns[slot].dot(other.turns[slot])))
	return most


static func _same(one: Fall.Pose, other: Fall.Pose) -> bool:
	return one.places == other.places and one.turns == other.turns


static func _level(point: Vector3) -> Vector3:
	return Vector3(point.x, 0.0, point.z)


func _the_shape_has_weight_and_boxes() -> String:
	for who: String in bodies:
		var shape := Shape.measure(_skeleton(who))
		var boxed := 0
		for part in shape.parts:
			if part.mass <= 0.0 or part.girth <= 0.0:
				return "%s: %s weighs %f and is %f thick" % [who, part.name, part.mass, part.girth]
			boxed += 1 if part.hull.size() == 8 else 0
		if boxed * 2 < shape.parts.size():
			return "%s: only %d of %d parts have a box" % [who, boxed, shape.parts.size()]
	return ""


func _a_blow_is_read_at_its_fastest() -> String:
	# A part that comes down ever faster, and stops in the last look before contact.
	var now := [0.0]
	var attack := Blow.measure(func(at: float) -> void: now[0] = minf(at, 0.48),
		func() -> Vector3: return Vector3(0.0, 2.0 - 5.0 * now[0] * now[0], 0.4), 0.5)
	var expected := 5.0 * (0.48 * 0.48 - 0.46 * 0.46) / Blow.STEP
	if not (attack.motion as Vector3).is_equal_approx(Vector3.DOWN) or absf(attack.speed - expected) > 0.01:
		return "read as %s, not down at %f" % [attack, expected]
	return ""


func _a_blow_lands_on_the_near_side() -> String:
	var attack := {"motion": Vector3.BACK, "speed": 24.0, "at": Vector3(0.0, 5.0, 1.0)}
	# The striker stands east of the body and faces west.
	var blow: Blow = Blow.landed(attack, Transform3D(Basis(Vector3.UP, -PI / 2.0), Vector3(3.0, 0.0, 0.0)),
		Vector3(2.0, 0.0, 0.0), 0.2, 0.7, 1.1)
	if not blow.toward.is_equal_approx(Vector3.LEFT) or not blow.motion.is_equal_approx(Vector3.LEFT):
		return "goes %s, away %s" % [blow.motion, blow.toward]
	if not blow.at.is_equal_approx(Vector3(0.2, 1.1, 0.0)) or blow.force != Blow.MOST_FORCE:
		return "lands at %s with %f" % [blow.at, blow.force]
	if not blow.turned(PI / 2.0).toward.is_equal_approx(Vector3.BACK):
		return "turned it goes %s" % blow.turned(PI / 2.0).toward
	return ""


func _ground_has_the_drawn_height() -> String:
	var steps := func(cell: Vector2i) -> Vector4i:
		return Vector4i(cell.x % 3, (cell.x + 1) % 3, (cell.x + cell.y) % 3, (cell.y + 1) % 3)
	var ground := Ground.new(SPOT, func(cell: Vector2i) -> Dictionary:
		return {"corners": Vector4(steps.call(cell)) * 0.3, "solid": false, "boxes": [] as Array[AABB]})
	for point: Vector2 in [Vector2(0.1, 0.3), Vector2(-0.4, 0.2), Vector2(1.3, -0.9), Vector2(-1.7, 1.2)]:
		var at := Vector2(SPOT.x, SPOT.z) + point
		var cell := Vector2i(at.floor())
		var drawn := Kit.ground_height({"corners": steps.call(cell)}, 0.3, at.x - cell.x, at.y - cell.y)
		if absf(ground.height(point.x, point.y) + SPOT.y - drawn) > 0.0001:
			return "%s: %f, drawn %f" % [point, ground.height(point.x, point.y) + SPOT.y, drawn]
	return ""


func _it_goes_the_way_it_was_struck_and_lies_down() -> String:
	for who: String in bodies:
		for way in SIDES:
			var fall := _fall(who, _blow(who, way))
			var from := fall.middle()
			var pose := fall.pose_at(Fall.END)
			var went := _level(fall.middle() - from)
			if went.dot(way) < 0.1 or went.normalized().dot(way) < 0.7:
				return "%s struck toward %s went %s" % [who, way, went]
			var low := INF
			var high := -INF
			for point in _drawn(who, fall, pose):
				low = minf(low, point.y)
				high = maxf(high, point.y)
			if low < -SUNK or low > AFLOAT or high > LYING[who]:
				return "%s struck toward %s lies from %f to %f" % [who, way, low, high]
	return ""


func _every_frame_rate_shows_the_same() -> String:
	for who: String in bodies:
		var blow := _blow(who, Vector3.RIGHT)
		var straight := {}
		for seconds: float in [0.1, 0.5, 1.0, Fall.END]:
			straight[seconds] = _fall(who, blow).pose_at(seconds)
		for rate: float in [144.0, 60.0, 7.0]:
			var fall := _fall(who, blow)
			var frame := 0
			for seconds: float in straight:
				while frame / rate < seconds:
					fall.pose_at(frame / rate)
					frame += 1
				if _differ(fall.pose_at(seconds), straight[seconds]) > SAME:
					return "%s at %f s differs at %f frames a second" % [who, seconds, rate]
			# A hit stop shows an earlier moment again.
			if _differ(fall.pose_at(0.5), straight[0.5]) > SAME or _differ(fall.pose_at(9.0), straight[Fall.END]) > SAME:
				return "%s looked at again differs" % who
	return ""


func _it_is_at_rest_by_the_end() -> String:
	for who: String in bodies:
		for way in SIDES:
			var fall := _fall(who, _blow(who, way, Blow.MOST_FORCE))
			var before := fall.pose_at(Fall.END - 0.05)
			if _differ(before, fall.pose_at(Fall.END)) > 0.002:
				return "%s struck toward %s still moves by %f" % [who, way, _differ(before, fall.pose_at(Fall.END))]
	return ""


func _what_still_shakes_at_the_end_is_stilled() -> String:
	var fall := _fall("bat", _blow("bat", Vector3.RIGHT))
	var before := fall.start
	var last := fall.start
	var shaken := 0.0
	while not fall.ended():
		before = last
		last = fall.next()
		if fall._step == int(Fall.STILL_FROM * Fall.STEPS_PER_SECOND):
			shaken = _differ(before, last)
		for i in fall._prev.size():
			fall._prev[i].x += 0.004 if fall._step % 2 else -0.004
	if shaken < 0.002:
		return "nothing shook when the stilling began: %f" % shaken
	return "" if _differ(before, last) < shaken * 0.3 else "it still moves by %f in its last step" % _differ(before, last)


func _the_hardest_blow_keeps_it_near() -> String:
	for who: String in bodies:
		for way in SIDES:
			var fall := _fall(who, _blow(who, way, Blow.MOST_FORCE))
			for step in range(4, Fall.LAST_STEP + 1, 4):
				fall.pose_at((step + 0.5) * Fall.STEP)
				var off := _level(fall.middle()).length()
				if off > Fall.ROOM + 0.001:
					return "%s struck toward %s is %f m off at step %d" % [who, way, off, step]
	return ""


func _a_wall_stops_it() -> String:
	for who: String in bodies:
		for way in SIDES:
			var fall := _fall(who, _blow(who, way, Blow.MOST_FORCE), _walled(way, 0.5))
			var deepest := 0.0
			for point in _drawn(who, fall, fall.pose_at(Fall.END)):
				deepest = maxf(deepest, way.dot(point) - 0.5)
			if deepest > IN_WALL:
				return "%s struck toward %s lies %f m in the wall" % [who, way, deepest]
	return ""


func _one_wedged_in_a_wall_is_not_thrown() -> String:
	for who: String in bodies:
		var fall := _fall(who, _blow(who, Vector3.RIGHT), _walled(Vector3.RIGHT, 0.05))
		for step in range(1, 61):
			fall.pose_at((step + 0.5) * Fall.STEP)
			if fall.fastest() > 12.0:
				return "%s flies off at %f m/s" % [who, fall.fastest()]
	return ""


func _shut_in_it_stays_in_its_cell() -> String:
	var own := Vector2i(floori(SPOT.x), floori(SPOT.z))
	for who: String in bodies:
		var fall := _fall(who, _blow(who, Vector3.RIGHT, Blow.MOST_FORCE),
			func(cell: Vector2i) -> Dictionary: return _open(cell) if cell == own else {})
		fall.pose_at(Fall.END)
		var middle := _level(fall.middle())
		if absf(middle.x) > 0.5 or absf(middle.z) > 0.5:
			return "%s lies at %s among cells nobody knows" % [who, middle]
	return ""


func _what_is_learned_later_moves_nothing() -> String:
	var own := Vector2i(floori(SPOT.x), floori(SPOT.z))
	var known := {own: true}
	var fall := _fall("bat", _blow("bat", Vector3.RIGHT),
		func(cell: Vector2i) -> Dictionary: return _open(cell) if known.has(cell) else {})
	var early := fall.pose_at(0.3)
	for x in range(-2, 3):
		for y in range(-2, 3):
			known[own + Vector2i(x, y)] = true
	var end := fall.pose_at(Fall.END)
	if _differ(fall.pose_at(0.3), early) > SAME or _differ(fall.pose_at(Fall.END), end) > SAME:
		return "it moved once the cells about it were known"
	return ""


func _it_lies_on_a_slope() -> String:
	# One step a cell up to the east, the steepest anyone walks.
	var rise := func(cell: Vector2i) -> Dictionary:
		var west := SPOT.y + (cell.x - SPOT.x) * 0.3
		return {"corners": Vector4(west, west + 0.3, west, west + 0.3), "solid": false, "boxes": [] as Array[AABB]}
	for who: String in bodies:
		for way in SIDES:
			var fall := _fall(who, _blow(who, way), rise)
			var low := INF
			for point in _drawn(who, fall, fall.pose_at(Fall.END)):
				low = minf(low, point.y - point.x * 0.3)
			if low < -SUNK or low > AFLOAT:
				return "%s struck toward %s is %f off the slope" % [who, way, low]
	return ""


## Beside a rock, land not known or a corner of rock on a slope a body goes down as on open ground.
func _what_bounds_a_slope_throws_nothing() -> String:
	bodies.hero.wear({"hand": "spear", "body": ""})
	bodies.hero._gear.show(bodies.hero._look)
	var rng := RandomNumberGenerator.new()
	rng.seed = 9
	for n in 24:
		var bounds: String = ["rock", "unknown", "corner"][n % 3]
		var spot := SPOT + Vector3(rng.randf_range(-0.45, 0.45), 0.0, rng.randf_range(-0.45, 0.45))
		var read := func(cell: Vector2i) -> Dictionary:
			var off := cell - Vector2i(Vector2(SPOT.x, SPOT.z).floor())
			if bounds == "unknown" and off.x > 0:
				return {}
			var west := spot.y + (cell.x - spot.x) * 0.3
			return {"corners": Vector4(west, west + 0.3, west, west + 0.3), "boxes": [] as Array[AABB],
				"solid": bounds == "rock" and off.x == 1 or bounds == "corner" and maxi(off.x, -off.y) == 1}
		var way := Vector3.FORWARD.rotated(Vector3.UP, rng.randf() * TAU)
		var fall := Fall.new(_skeleton("hero"), _stand("hero"), _blow("hero", way), Ground.new(spot, read),
			Vector3(0.0, Fall.ROOM, 0.0), 0, bodies.hero._gear.held())
		var before := fall.points()
		while not fall.ended():
			fall.next()
			var now := fall.points()
			for i in now.size():
				if now[i].y - before[i].y > LEAP or _level(now[i]).distance_to(_level(before[i])) > THROWN:
					return "by %s at %s, step %d: point %d leaps from %s to %s" % [bounds, spot - SPOT, fall._step, i, before[i], now[i]]
			before = now
		var low := _off_the_slope(fall, spot, read)
		if low < -SUNK or low > AFLOAT:
			return "by %s at %s it comes to rest %f m off the slope" % [bounds, spot - SPOT, low]
	return ""


## In a corner between rocks one cell thick a body stays on its side of them.
func _a_corner_of_rock_throws_nobody() -> String:
	var rng := RandomNumberGenerator.new()
	rng.seed = 3
	for n in 8:
		var spot := SPOT + Vector3(rng.randf_range(0.3, 0.42), 0.0, rng.randf_range(-0.42, -0.3))
		var read := func(cell: Vector2i) -> Dictionary:
			var off := cell - Vector2i(Vector2(SPOT.x, SPOT.z).floor())
			return _open(cell).merged({"solid": maxi(off.x, -off.y) == 1}, true)
		var way := Vector3.FORWARD.rotated(Vector3.UP, rng.randf() * TAU)
		var fall := Fall.new(_skeleton("hero"), _stand("hero"), _blow("hero", way), Ground.new(spot, read))
		var before := fall.middle()
		while not fall.ended():
			fall.next()
			if fall.middle().distance_to(before) > LEAP:
				return "at %s, step %d: thrown from %s to %s" % [spot - SPOT, fall._step, before, fall.middle()]
			before = fall.middle()
	return ""


## How far the lowest corner of its boxes is off a slope of one step a cell up to the east, where
## the ground is open.
static func _off_the_slope(fall: Fall, spot: Vector3, read: Callable) -> float:
	var low := INF
	for joint in fall._joints:
		for corner in joint.hull:
			var at := fall._pos[joint.origin] + joint.basis * corner
			var known: Dictionary = read.call(Vector2i(floori(spot.x + at.x), floori(spot.z + at.z)))
			if not known.is_empty() and not known.solid:
				low = minf(low, at.y - at.x * 0.3)
	return low


func _a_flock_lies_apart() -> String:
	var spreads: Array[Vector3] = [Vector3(-0.1, 0.42, 0.5), Vector3(0.6, 0.22, -0.7), Vector3(-1.1, 0.38, 0.9),
		Vector3(1.1, 0.44, 0.2), Vector3(-0.6, 0.18, -0.3)]
	var lie: Array[Vector3] = []
	for spread in spreads:
		var fall := _fall("bat", _blow("bat", Vector3.RIGHT), _open, spread)
		fall.pose_at(Fall.END)
		lie.append(_level(fall.middle()))
	print("a flock lies at %s" % [lie])
	for i in lie.size():
		for j in i:
			if lie[i].distance_to(lie[j]) < FLOCK_APART:
				return "bats %d and %d lie at %s and %s" % [j, i, lie[j], lie[i]]
	return ""


func _the_stance_passes_into_the_fall() -> String:
	for who: String in bodies:
		var skeleton := _skeleton(who)
		var before := Probe.bones(skeleton)
		var fall := _fall(who, _blow(who, Vector3.RIGHT))
		var held := fall.shown(_captured(skeleton), _stand(who))
		fall.put(skeleton, fall.pose_at(1.0), held, 0.0)
		var after := Probe.bones(skeleton)
		for bone in before.size():
			if not before[bone].is_equal_approx(after[bone]):
				return "%s: bone %s jumps as it is struck" % [who, skeleton.get_bone_name(bone)]
		if _differ(fall.pose_at(0.0), held) > SAME:
			return "%s does not begin as it stood" % who
	return ""


func _the_worker_shows_what_one_thread_does() -> String:
	for who: String in bodies:
		var alone := _fall(who, _blow(who, Vector3.RIGHT))
		var poses: Array[Fall.Pose] = [alone.start]
		while not alone.ended():
			poses.append(alone.next())
		var before := Run.waited
		# Asked for its end at once, then every step from the first; and, anew, step by step.
		var ahead := Run.new(_fall(who, _blow(who, Vector3.RIGHT)))
		if not _same(ahead.pose_at(Fall.END), poses[-1]):
			return "%s: the end the worker has is another" % who
		if Run.waited != before + 1:
			return "%s: the frame waited %d times for the end" % [who, Run.waited - before]
		var along := Run.new(_fall(who, _blow(who, Vector3.RIGHT)))
		for step in Fall.LAST_STEP + 1:
			var expected := poses[mini(step, poses.size() - 1)]
			for run: Run in [ahead, along]:
				if not _same(run.pose_at((step + 0.5) * Fall.STEP), expected):
					return "%s: step %d of the worker is another" % [who, step]
		if not ahead.landing()[0] > 0.0 or ahead.landing()[0] != alone.landed:
			return "%s lands at %f, the worker has %s" % [who, alone.landed, ahead.landing()]
		ahead.rest()
		if not _same(ahead.pose_at(Fall.END + 1.0), poses[-1]):
			return "%s does not lie as it came to rest" % who
		along.stop()
	return ""


func _a_run_may_be_dropped_at_any_time() -> String:
	for i in 24:
		var body := Creature.new("cave_bat", i)
		root.add_child(body)
		var stand := RigPose.transform_under(body.skeleton, body)
		var run := Run.new(Fall.new(body.skeleton, stand, _blow("bat", Vector3.RIGHT), Ground.new(SPOT, _open)))
		run.pose_at(i * 0.02)
		body.free()
		# A run that is only let go of ends by itself.
		if i % 4 != 0:
			run.stop()
			run.stop()
	return "" if Run.active == 0 else "%d fall workers still active after dropping runs" % Run.active
