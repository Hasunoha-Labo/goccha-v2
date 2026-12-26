extends SceneTree
## Every body on many legs as the world turns it (crates/sim/src/explore/motion/turn.rs), by any angle, at its
## own rate, or those of all enemies if it is none yet, and at slower ones, as it stands, as it walks and in a wind-up whose blow comes in the tick it has
## come round: the body faces where the world has it, a foot that bears it stays where it is, no leg crosses the one
## beside it or bends past its joints, nothing jumps, and every frame rate shows the same.

const Body := preload("res://actor/tests/many_legs_body.gd")
const EnemyRecord := preload("res://actor/tests/enemy_record.gd")
const Shares := preload("res://actor/tests/shares.gd")
const TICK := 1.0 / 64.0
const SEED := 136
const TURNS := 5
## The least and the most it turns by [rad].
const ANGLES := Vector2(PI / 12.0, PI)
## Rates no enemy has yet: [rad/s, rad/s²].
const SLOWER := [Vector2(3.5, 14.0), Vector2(1.6, 5.0)]
## Ticks to a frame: 240, 60 and 30 a second, and 21, where one spans three ticks.
const FRAMES := [64.0 / 240.0, 64.0 / 60.0, 64.0 / 30.0, 3.0]
## Every so many turns are shown at the first of them too.
const FINE := 3
const PHASES := ["idle", "move", "windup"]
## A sole lower than this stands, and one lower than this over where it was may still bear [m].
const STANDS := 0.004
## The most there may be of each. `slip` and `drift`: how far a foot that bears goes in a tick, and while it stands
## [m]; `sunk`: how deep one is [m]; `kink`: how far a joint of a leg turns in a tick [rad], and `jump`: how much the
## trunk changes its pace in one [m], as in many_legs_joins_test.gd; `fold`: how far a knee does (tools/art/joints/
## plans.py) [degrees]; `apart`: how far 240 and 60 frames a second have the trunk from each other at one moment [m];
## `left`: how far off its place a foot is left [m]; `faces`: how far off the world's way it faces [rad]. That no leg
## goes through another is many_legs_clear_test.gd's. The most that was measured: slip 0.0032, as a strike takes the
## feet over; kink 1.09 at 10 rad/s, whose swings last two ticks; apart 0.033, where a foot lifts a tick later.
const LIMITS := {"slip": 0.0035, "drift": 0.012, "sunk": 0.012, "kink": 1.15, "jump": 0.1, "fold": 167.0, "apart": 0.04, "left": 0.03, "faces": 0.001}

## What a body that is no enemy yet does wrong at the rate of another: how much more of what [as LIMITS]. As an enemy
## it is held to LIMITS at its own rate.
const KNOWN := {"dune_scorpion, windup at 8.4 rad/s": {"slip": 0.0015}}


func _initialize() -> void:
	_run.call_deferred()


static func bodies() -> Array:
	return Body.kinds()


func _run() -> void:
	Shares.run(self, _trial)


func _trial(kind: String) -> String:
	var failed := false
	for rate: Vector2 in rates(kind):
		for phase: String in PHASES:
			var dice := RandomNumberGenerator.new()
			dice.seed = SEED
			var worst := {}
			for name: String in LIMITS:
				worst[name] = [0.0, ""]
			for i in TURNS:
				var angle := dice.randf_range(ANGLES.x, ANGLES.y) if i > 1 else ANGLES[i]
				var rows := Body.turned(phase, angle * (1.0 if i % 2 == 0 else -1.0), rate)
				var shown := {}
				for frame: float in FRAMES.slice(0 if i % FINE == 0 else 1):
					_turn(kind, rows, frame, "by %.0f degrees, %.2f ticks a frame" % [rad_to_deg(angle), frame], worst, shown)
			var case := "%s, %s at %.1f rad/s" % [kind, phase, rate.x]
			var known: Dictionary = KNOWN.get(case, {}) if EnemyRecord.of(kind).is_empty() else {}
			print("%s: %s" % [case, ", ".join(worst.keys().map(func(name: String) -> String: return "%s %.4f" % [name, worst[name][0]]))])
			for name: String in LIMITS:
				if worst[name][0] > LIMITS[name] + known.get(name, 0.0):
					print("  over %s: %.4f: %s" % [name, worst[name][0], worst[name][1]])
					failed = true
	return "a turn is not as it has to be" if failed else ""


## The slower ones and that of the enemy `of`, or those of them all for a body that is none.
static func rates(of := "") -> Array:
	var out: Array = SLOWER.duplicate()
	for kind: String in EnemyRecord.ids() if EnemyRecord.of(of).is_empty() else [of]:
		var turning: Variant = EnemyRecord.of(kind).turning
		if turning != null:
			out.append(Vector2(deg_to_rad(turning.degrees_per_second), deg_to_rad(turning.degrees_per_second_squared)))
	return out


## Shows it in frames of so many ticks. `shown` keeps where its bones were at each moment, for the next frame rate.
func _turn(kind: String, rows: Array[Dictionary], frame: float, told: String, worst: Dictionary, shown: Dictionary) -> void:
	var body := Body.new(root, kind)
	var bones: Skeleton3D = body.figure.skeleton
	var limbs: PackedInt32Array = Body.limbs(body.figure)
	var stood := PackedVector3Array()
	var from := PackedVector3Array()
	var bent: Array[Quaternion] = []
	var trunk := PackedVector3Array()
	var gone := PackedVector3Array()
	var lifts := PackedFloat32Array()
	var homes := PackedVector3Array()
	var names := PackedStringArray()
	for bone in bones.get_bone_count():
		names.append(bones.get_bone_name(bone))
	var clock := 0.0
	var last := 0
	while clock + 0.001 < rows.size():
		var tick := floori(clock + 0.001)
		var row := rows[tick]
		body.show(row, clock)
		var when := "%s, tick %.2f (%s)" % [told, clock, row.phase]
		var spans := maxf(frame, 1.0)
		Body.note(worst.faces, absf(angle_difference(body.figure.rotation.y, row.heading)), when)
		var soles := body.soles()
		var into: Transform3D = body.figure.global_transform.affine_inverse()
		if from.is_empty():
			from = soles.duplicate()
			homes = body.figure._homes
		# In a long frame one may have been up and down again.
		var lifted := PackedFloat32Array()
		for leg in soles.size():
			lifted.append(body.figure._gait._taken[leg] + (0.0 if body.figure._gait._is_down(leg) else 0.5))
		if lifts.is_empty():
			lifts = lifted
		for leg in body.ends.size():
			var name: String = body.ends[leg]
			var say := when + ", " + name
			var tibia := body.place(name).origin
			var femur := body.place(body.figure._row.planted[leg]).origin
			Body.note(worst.sunk, -soles[leg].y, say)
			Body.note(worst.fold, rad_to_deg((tibia - femur).angle_to(soles[leg] - tibia)), say)
			if not stood.is_empty() and soles[leg].y < STANDS and stood[leg].y < STANDS and lifted[leg] == lifts[leg] and lifted[leg] == floorf(lifted[leg]):
				# Further than one tick has it go for each of them, however few frames show it.
				Body.note(worst.slip, _level(soles[leg] - stood[leg]).length() / spans, say)
				Body.note(worst.drift, _level(soles[leg] - from[leg]).length(), say)
			else:
				from[leg] = soles[leg]
			if tick == rows.size() - 1 and row.phase == "idle":
				# What its stand does with a foot by then is not what it is left at.
				Body.note(worst.left, _level(into * body.figure._gait._to[leg] - homes[leg]).length(), say)
		var turns: Array[Quaternion] = []
		var now := PackedVector3Array()
		var goes := PackedVector3Array()
		var to_figure := into * bones.global_transform
		var struck: bool = row.phase == "strike" or (row.phase == "recover" and tick - row.start < 12) or (row.phase == "windup" and tick - row.start > 0.65 * row.ticks)
		for bone in bones.get_bone_count():
			turns.append(bones.get_bone_pose_rotation(bone))
			now.append(to_figure * bones.get_bone_global_pose(bone).origin)
			if bent.is_empty():
				continue
			if bone in limbs:
				Body.note(worst.kink, turns[bone].angle_to(bent[bone]) / spans, when + ", " + names[bone])
			goes.append((now[bone] - trunk[bone]) / spans)
			# In the body's own frame, where a turn itself has nothing move.
			if not gone.is_empty() and not bone in limbs and not struck:
				Body.note(worst.jump, goes[bone].distance_to(gone[bone]), when + ", " + names[bone])
		if frame < 2.0 and absf(clock - roundf(clock)) < 0.001:
			var key := roundi(clock)
			if shown.has(key):
				for bone in now.size():
					if bone in limbs:
						continue
					Body.note(worst.apart, now[bone].distance_to(shown[key][bone]), when + ", " + names[bone])
			else:
				shown[key] = now
		bent = turns
		trunk = now
		gone = goes
		stood = soles
		lifts = lifted
		clock += frame
	body.free_it()


static func _level(way: Vector3) -> Vector2:
	return Vector2(way.x, way.z)
