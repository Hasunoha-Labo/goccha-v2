extends "res://actor/tests/one_hold_test.gd"
## Blows of a body that the world still turns to whom it strikes, from anywhere round it, as it stands and
## out of a walk, with everything it can hold: the blow takes up the pose shown, no joint leaves its range,
## both fists stay on the haft, and each foot is where its steps have it.

const Turner := preload("res://actor/tests/turner.gd")
const TICKS := 64.0
## Angles tried with each thing, each in its own part of the way round.
const ROUND := 6
const RATES: Array[float] = [30.0, 60.0, 144.0]
const PHASES := {"windup": 14, "strike": 6, "recover": 20}
## How far a blow is from the pose it is found in: a foot too far off is brought into reach at once
## (gait.gd short). And how far a foot that stands is from where its steps have it (Gait.Stance.THERE) [m].
const JOINS := 0.015
const FEET := 0.004

var _most := {}


func _run() -> void:
	var made := _install_generated_definitions()
	var rng := RandomNumberGenerator.new()
	rng.seed = 42803
	for key: String in [""] + Array(CombatGear.weapon_keys()) + made:
		for part in ROUND:
			var body: String = ARMOURS[(part / 2 + key.length()) % ARMOURS.size()]
			_strikes(key, body, (part + rng.randf()) * TAU / ROUND - PI, 2.4 if part % 2 == 0 else 0.0, RATES[part % RATES.size()])
	MadeWeapons.restore()
	for what: String in _most:
		print("most %s: %.4f (%s)" % [what, _most[what][0], _most[what][1]])
	if not _failures.is_empty():
		push_error("%d failures:\n%s" % [_failures.size(), "\n".join(_failures.slice(0, 25))])
		quit(1)
		return
	print("GOCCHA_TEST_OK")
	quit()


func _note(what: String, much: float, who: String, limit: float) -> void:
	if much > float(_most.get(what, [-INF])[0]):
		_most[what] = [much, who]
	if much > limit:
		_fail("%s: %s %.4f, at most %.4f" % [who, what, much, limit])


func _strikes(key: String, body: String, aside: float, speed: float, fps: float) -> void:
	var who := "%s %s, %.0f degrees aside, %.1f m/s, %d fps" % [key, body, rad_to_deg(aside), speed, fps]
	var figure := _hero(key, body)
	var joints := JointRange.new(figure.skeleton())
	var turner := Turner.new()
	var seconds := 1.0
	for i in roundi(0.7 * fps):
		seconds += 1.0 / fps
		figure.off = 0.0
		figure.place(figure.position + Vector3(0.0, 0.0, speed / fps), 0.0, speed > 0.0, seconds)
		figure.advance(1.0 / fps)
	turner.bound = aside
	var before := _places(figure)
	var start := seconds
	var began := seconds
	for phase: String in PHASES:
		# The blow lands once it has turned.
		var lasts: float = PHASES[phase] / TICKS
		if phase == "windup":
			lasts = maxf(lasts, Turner.takes(aside))
		while seconds < start + lasts:
			var progress := (seconds - start) / lasts
			figure.off = turner.left()
			figure.place(figure.position, turner.heading, false, seconds)
			figure.present_combat({"phase": phase, "heading": turner.heading, "phase_start_tick": start * TICKS,
					"phase_end_tick": (start + lasts) * TICKS}, progress, false)
			var when := "%s, %s %.2f" % [who, phase, progress]
			if seconds == began:
				var now := _places(figure)
				for bone in now.size():
					_note("from the pose shown", now[bone].distance_to(before[bone]), "%s of %s" % [bone, when], JOINS)
			if key != "":
				_check_pose_invariants(figure, joints, "turned", when, false)
			else:
				_check_joints(joints, "turned", when)
			var skeleton: Skeleton3D = figure.skeleton()
			for i in figure._gait.legs.size():
				if figure._stance.feet[i].takes > 0.0:
					continue
				var foot: Transform3D = skeleton.global_transform * skeleton.get_bone_global_pose(figure._gait.legs[i].foot)
				_note("foot that stands off its steps", foot.origin.distance_to(figure._stance.feet[i].at.origin), when, FEET)
			seconds += 1.0 / fps
			turner.on(1.0 / fps)
		start += lasts
	_note("still to turn", absf(turner.left()), who, 0.001)
	figure.free()


## Hips and ankles are where a run and the steps round leave them (gait.gd).
func _check_joints(joints: JointRange, _bucket: String, when: String, _has := {}) -> void:
	for row in joints.measure():
		if not row[0].begins_with("hip") and not row[0].begins_with("ankle"):
			_note("%s beyond range" % row[0].strip_edges(), row[2], when, 0.0)


func _places(figure: Node3D) -> PackedVector3Array:
	var sk: Skeleton3D = figure.skeleton()
	var out := PackedVector3Array()
	for bone in sk.get_bone_count():
		out.append(sk.global_transform * sk.get_bone_global_pose(bone).origin)
	if figure.weapon() != null:
		out.append(figure.weapon().global_transform * Vector3(0.0, figure.weapon().mesh.get_aabb().end.y, 0.0))
	return out
