extends SceneTree
## Every body on two legs that steps round (creature_bodies.gd `rounds`) as the world turns it, by the same angles, at
## the same rates and frame rates as many_legs_turn_test.gd: the body faces where the world has it, a foot that
## bears it stays where it is, nothing jumps, every frame rate shows the same, and it stands as before once it has
## come round.

const Creature := preload("res://actor/creature_figure.gd")
const Body := preload("res://actor/tests/many_legs_body.gd")
const Rates := preload("res://actor/tests/many_legs_turn_test.gd")
const TICK := 1.0 / 64.0
const SEED := 136
const TURNS := 5
const FINE := 3
## The quickest that a body on feet turns, the beetle [rad/s]; the bat, which is quicker, flies. At its 10 rad/s two
## feet slide by up to 0.05 m a tick: they do not come after such a turn.
const QUICKEST := 6.1
const PHASES := ["idle", "move", "windup"]
## A foot whose lowest corner is lower than this bears [m].
const STANDS := 0.004
## How much more there may be of each than as the body goes straight, as many_legs_turn_test.gd has them: what its
## clips have its feet do as it sets off or strikes is not the turn's. `slip` and `drift` are of the middle of a foot
## that bears.
const LIMITS := {"slip": 0.0035, "drift": 0.012, "sunk": 0.012, "kink": 1.15, "jump": 0.1, "apart": 0.04, "left": 0.001, "faces": 0.001}


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	var failed := false
	var turned := 0
	for kind: String in Creature.Bodies.ROWS:
		if not Creature.Bodies.ROWS[kind].get("rounds", false):
			continue
		if not OS.get_cmdline_user_args().is_empty() and not kind in OS.get_cmdline_user_args():
			continue
		var rates := Rates.rates().filter(func(rate: Vector2) -> bool: return rate.x < QUICKEST)
		for phase: String in PHASES:
			var straight := _nothing()
			var seen := []
			for rate: Vector2 in rates:
				var dice := RandomNumberGenerator.new()
				dice.seed = SEED
				var worst := _nothing()
				for i in TURNS:
					var angle := dice.randf_range(Rates.ANGLES.x, Rates.ANGLES.y) if i > 1 else Rates.ANGLES[i]
					var rows := Body.turned(phase, angle * (1.0 if i % 2 == 0 else -1.0), rate)
					var ahead := _straightened(rows)
					var shown := {}
					var went := {}
					for frame: float in Rates.FRAMES.slice(0 if i % FINE == 0 else 1):
						var told := "by %.0f degrees, %.2f ticks a frame" % [rad_to_deg(angle), frame]
						_turn(kind, rows, frame, told, worst, shown)
						_turn(kind, ahead, frame, told, straight, went)
				seen.append(worst)
				turned += 1
			print("%s, %s, straight: %s" % [kind, phase, _told(straight)])
			for i in seen.size():
				print("  at %.1f rad/s: %s" % [rates[i].x, _told(seen[i])])
				for name: String in LIMITS:
					if seen[i][name][0] > LIMITS[name] + straight[name][0]:
						print("  over %s: %.4f: %s" % [name, seen[i][name][0], seen[i][name][1]])
						failed = true
	if failed or turned == 0:
		push_error("a turn is not as it has to be")
		quit(1)
		return
	print("GOCCHA_TEST_OK")
	quit()


## The same going as fast at every moment, but straight on.
static func _straightened(rows: Array[Dictionary]) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	var gone := 0.0
	for i in rows.size():
		gone += _level(rows[i].at - rows[maxi(i - 1, 0)].at)
		out.append(rows[i].merged({"heading": rows[0].heading, "at": Vector3(sin(rows[0].heading), 0.0, cos(rows[0].heading)) * gone}, true))
	return out


static func _nothing() -> Dictionary:
	var out := {}
	for name: String in LIMITS:
		out[name] = [0.0, ""]
	return out


static func _told(worst: Dictionary) -> String:
	return ", ".join(worst.keys().map(func(name: String) -> String: return "%s %.4f" % [name, worst[name][0]]))


func _turn(kind: String, rows: Array[Dictionary], frame: float, told: String, worst: Dictionary, shown: Dictionary) -> void:
	var body := Creature.new(kind, 0)
	root.add_child(body)
	var bones: Skeleton3D = body.skeleton
	var weight: RefCounted = body._weight
	var legs := PackedInt32Array()
	for leg: PackedInt32Array in weight._legs:
		legs.append_array(leg)
	var soles: Array[Dictionary] = [weight._foot_corners(0), weight._foot_corners(1)]
	var hangs := soles[0].keys() + soles[1].keys()
	var bent: Array[Quaternion] = []
	var trunk := PackedVector3Array()
	var gone := PackedVector3Array()
	var stood := PackedVector3Array()
	var from := PackedVector3Array()
	var clock := 0.0
	while clock + 0.001 < rows.size():
		var tick := floori(clock + 0.001)
		var row := rows[tick]
		Body.present(body, row, clock)
		var when := "%s, tick %.2f (%s)" % [told, clock, row.phase]
		var spans := maxf(frame, 1.0)
		Body.note(worst.faces, absf(angle_difference(body.rotation.y, row.heading)), when)
		var feet := PackedVector3Array()
		for leg in 2:
			var middle := Vector3.ZERO
			var low := INF
			var count := 0
			for bone: int in soles[leg]:
				for corner: Vector3 in soles[leg][bone]:
					var at := bones.global_transform * bones.get_bone_global_pose(bone) * corner
					middle += at
					low = minf(low, at.y)
					count += 1
			feet.append(Vector3(middle.x / count, low, middle.z / count))
			var say := "%s, foot %d" % [when, leg]
			Body.note(worst.sunk, -low, say)
			if not stood.is_empty() and low < STANDS and stood[leg].y < STANDS:
				Body.note(worst.slip, _level(feet[leg] - stood[leg]) / spans, say)
				Body.note(worst.drift, _level(feet[leg] - from[leg]), say)
			elif from.size() < 2:
				from.append(feet[leg])
			else:
				from[leg] = feet[leg]
		if tick == rows.size() - 1 and row.phase == "idle":
			Body.note(worst.left, maxf(absf(body._turning.skew[0]), absf(body._turning.skew[1])), when)
		var turns: Array[Quaternion] = []
		var now := PackedVector3Array()
		var goes := PackedVector3Array()
		var to_body := body.global_transform.affine_inverse() * bones.global_transform
		var struck: bool = row.phase == "strike" or (row.phase == "recover" and tick - row.start < 12) or (row.phase == "windup" and tick - row.start > 0.65 * row.ticks)
		for bone in bones.get_bone_count():
			turns.append(bones.get_bone_pose_rotation(bone))
			now.append(to_body * bones.get_bone_global_pose(bone).origin)
			if bent.is_empty():
				continue
			var name := when + ", " + bones.get_bone_name(bone)
			if bone in legs and not struck:
				Body.note(worst.kink, turns[bone].angle_to(bent[bone]) / spans, name)
			goes.append((now[bone] - trunk[bone]) / spans)
			if not gone.is_empty() and not bone in weight.limbs and not bone in hangs and not struck:
				Body.note(worst.jump, goes[bone].distance_to(gone[bone]), name)
		if frame < 2.0 and absf(clock - roundf(clock)) < 0.001:
			var key := roundi(clock)
			if shown.has(key):
				for bone in now.size():
					if bone in weight.limbs or bone in hangs:
						continue
					Body.note(worst.apart, now[bone].distance_to(shown[key][bone]), when + ", " + bones.get_bone_name(bone))
			else:
				shown[key] = now
		bent = turns
		trunk = now
		gone = goes
		stood = feet
		clock += frame
	body.free()


static func _level(way: Vector3) -> float:
	return Vector2(way.x, way.z).length()
