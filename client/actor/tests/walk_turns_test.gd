extends "res://actor/tests/walk_sway_test.gd"
## Over starts, changes of pace, turns, stops and starts again nothing of what goes along with the steps
## jumps more than with empty hands, and no joint leaves its range, with everything held in both hands.

## Between frames of 1/60 s, the most that the pace of a part changes by over the course: turns [deg], places [m].
const JOLT := {"chest": 2.5, "head": 2.5, "hand": 0.012, "tip": 0.045}
## How fast a pace changes [m/s2].
const RAMP := 6.0
## The same as JOLT for the hand and the end of what it holds, whirling to and fro [m].
const WHIRLS := {"hand": 0.02, "tip": 0.065}
const Turner := preload("res://actor/tests/turner.gd")


func _look_at(keys: Array, _made: Array[String], rng: RandomNumberGenerator) -> void:
	var whirls := RandomNumberGenerator.new()
	whirls.seed = 42803
	for key: String in keys:
		var figure := _hero(key, "")
		if figure._gear.is_in_both_hands():
			for body: String in ["", "scale_armor"]:
				for carried: bool in [true, false]:
					_nothing_jumps(key, body, rng, carried)
				_goes_to_and_fro(key, body, whirls)
		figure.free()


## Starts, another pace, a turn, a stop, and off again before the feet are at rest.
func _nothing_jumps(key: String, body: String, rng: RandomNumberGenerator, carried: bool) -> void:
	var course := [[0.5, rng.randf_range(0.5, 1.2), 0.0], [0.6, rng.randf_range(1.8, 3.2), 0.0], [0.5, 2.4, rng.randf_range(-2.5, 2.5)],
			[rng.randf_range(0.05, 0.6), 0.0, 0.0], [0.5, 2.4, 0.0], [0.7, 0.0, 0.0]]
	if carried:
		# It turns on the spot too, and as it goes off.
		course.append_array([[0.7, 0.0, rng.randf_range(-PI, PI)], [0.6, 2.4, rng.randf_range(-PI, PI)], [0.6, 0.0, 0.0]])
	var bare := _along_course("", body, course, carried)
	var seen := _along_course(key, body, course, carried)
	for i in range(2, seen.size()):
		for name: String in JOLT:
			var most: float = JOLT[name]
			if name in Sway.PARTS:
				most = maxf(most, _jolt(bare, name, i))
			_note("%s jolt" % name, _jolt(seen, name, i), "%s %s frame %d of %s%s" % [key, body, i, course, "" if carried else ", handed"], most)


## Far round one way and the other while it walks, wherever in a stride the hips are: the joints stay in their
## range, and chest and head jump no more than they do with empty hands over the same course.
func _goes_to_and_fro(key: String, body: String, rng: RandomNumberGenerator) -> void:
	var course := []
	for again in 6:
		course.append_array([[rng.randf_range(0.2, 0.5), 2.8, 0.0], [0.3, 2.8, rng.randf_range(1.5, PI) * (1.0 if again % 2 == 0 else -1.0)]])
	var bare := _along_course("", body, course, true)
	var seen := _along_course(key, body, course, true)
	for name: String in JOLT:
		var frames := range(2, seen.size())
		var most: float = WHIRLS[name] if name in WHIRLS else frames.map(func(i: int) -> float: return _jolt(bare, name, i)).max()
		_note("%s jolt to and fro" % name, frames.map(func(i: int) -> float: return _jolt(seen, name, i)).max(), "%s %s along %s" % [key, body, course], most)


static func _jolt(seen: Array[Dictionary], name: String, i: int) -> float:
	return (seen[i][name] - 2.0 * seen[i - 1][name] + seen[i - 2][name] as Vector3).length()


func _along_course(key: String, body: String, course: Array, carried: bool) -> Array[Dictionary]:
	var figure := _hero(key, body)
	var joints := JointRange.new(figure.skeleton())
	var seen: Array[Dictionary] = []
	var turner := Turner.new()
	var speed := 0.0
	var pos := Vector3.ZERO
	for part: Array in course:
		turner.bound += part[2]
		for i in roundi(float(part[0]) / DT):
			if carried:
				turner.on(DT)
				figure.off = turner.left()
			else:
				turner.heading = turner.bound
			speed = move_toward(speed, part[1] * (1.0 + cos(turner.left())) * 0.5, RAMP * DT)
			pos += Vector3(sin(turner.bound), 0.0, cos(turner.bound)) * speed * DT
			figure.place(pos, turner.heading, part[1] > 0.0)
			figure.advance(DT)
			seen.append(Sway.look(figure))
			if key == "":
				continue
			for row in joints.measure():
				# The legs are the gait's.
				if row[0].begins_with("hip") or row[0].begins_with("knee") or row[0].begins_with("ankle"):
					continue
				_note("%s beyond range" % row[0].strip_edges(), row[2], "%s %s frame %d of %s" % [key, body, seen.size(), "%s%s" % [course, "" if carried else ", handed"]], 0.0)
	figure.free()
	return seen
