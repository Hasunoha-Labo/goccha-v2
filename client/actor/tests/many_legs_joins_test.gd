extends SceneTree
## From any motion of a body on many legs into any other, at whatever moment: no part of it, nor any joint,
## changes its pace suddenly, and no foot that stands goes along. A foot in the air goes on as in its walk.

const Body := preload("res://actor/tests/many_legs_body.gd")
const Shares := preload("res://actor/tests/shares.gd")
const TICK := 1.0 / 64.0
## The motions and how long the world has each last [ticks], a walk with its pace, turn and way. No body runs
## faster here than its own clip did in v1 (its stride at its quickest cadence).
const MOTIONS := {
	"idle": ["idle", 50], "walk": ["move", 50, 0.6, 0.8, 0.0], "run": ["move", 50, 1.8, 0.0, 0.2], "notice": ["notice", 110],
	"windup": ["windup", 48], "strike": ["strike", 6], "recover": ["recover", 44], "hurt": ["hurt", 10, 0.0, 0.0, 0.0, 4],
}
## Into which of them the world lets each run that is broken off, for a blow goes to its end or a hit.
const INTO := {
	"idle": ["walk", "run", "notice", "windup", "hurt"], "walk": ["idle", "run", "notice", "windup", "hurt"],
	"run": ["idle", "walk", "notice", "windup", "hurt"], "notice": ["idle", "walk", "run", "windup", "hurt"],
	"windup": ["hurt", "idle"], "strike": ["recover"], "recover": ["idle", "run", "windup", "hurt"],
	"hurt": ["idle", "walk", "run", "windup", "recover", "hurt"],
}
## At how many moments each is broken off.
const MOMENTS := 6
## The most the trunk and what hangs from it may change pace by in a tick, and as much for one struck
## (creature_joins_test.gd), and how far a joint of a leg may turn between two ticks [m a tick, rad]. The clips of
## the iron beetle in main have 0.069 m, 0.88 rad and, of a foot that stands, 0.073 m by this measure.
const JUMPS := 0.1
const STRUCK := 0.125
const KINKS := 1.0
const SLIPS := 0.003
## How many walks of any pace, turn and way are broken off by a clip, and how much of its pace a foot in the air may
## lose with that in a tick, where the walk would have had it keep it: half of what the trunk may [m a tick].
const WALKS := 48
const STOPS := 0.5 * JUMPS
const STANDS := 0.004


func _initialize() -> void:
	_run.call_deferred()


static func bodies() -> Array:
	return Body.kinds()


func _run() -> void:
	Shares.run(self, _trial)


func _trial(kind: String) -> String:
	var worst := {"jump": [0.0, ""], "struck": [0.0, ""], "kink": [0.0, ""], "slip": [0.0, ""], "stop": [0.0, ""]}
	var chance := RandomNumberGenerator.new()
	chance.seed = 229
	var joined := 0
	var told: Dictionary = Body.row(kind)
	var fastest: float = told.move_stride_m * told.max_cadence_hz
	for one: String in INTO:
		for other: String in INTO[one]:
			for moment in MOMENTS:
				var first: Array = MOTIONS[one].duplicate()
				var whole: int = first[1]
				var after := whole if one == "strike" else maxi(roundi(whole * (moment + chance.randf()) / MOMENTS), 1)
				var second: Array = MOTIONS[other].duplicate()
				for part: Array in [first, second]:
					if part[0] == "move":
						part[2] = minf(part[2], fastest)
				first = first + [0.0, 0.0, 0.0, 0, after].slice(first.size() - 2)
				var before: Array = {"strike": [["windup", 48]], "recover": [["windup", 48], ["strike", 6]]}.get(one, [["idle", 12 + moment * 31]])
				_watch(kind, before + [first, second], "%s broken off after %d ticks by %s" % [one, after, other], worst)
				joined += 1
	var swung := 0
	for walk in WALKS:
		var into: String = ["notice", "windup"][walk % 2]
		var goes := [chance.randf_range(0.3, fastest), chance.randf_range(-1.0, 1.0), chance.randf_range(-0.4, 0.4), 0]
		var after := chance.randi_range(8, 60)
		var before: Array = [["idle", 13], ["move", 100] + goes + [after]]
		var told_as := "walk at %.2f m/s, turning %.2f rad/s, %.2f rad aside, broken off after %d ticks by %s" % (goes.slice(0, 3) + [after, into])
		_watch(kind, before + [MOTIONS[into]], told_as, worst)
		swung += _goes_on(kind, before, MOTIONS[into], told_as, worst)
		joined += 1
	if swung < WALKS:
		return "only %d feet were in the air" % swung
	print("%s: %d feet in the air as a clip took over lost at most %.4f m a tick that their walk had them keep (%s)" % [
		kind, swung, worst.stop[0], worst.stop[1]])
	print("%s: over %d joins a part changes pace by %.3f m a tick at most (%s) and %.3f as it is struck (%s), a joint of a leg turns %.2f rad (%s), a foot that stands goes %.4f m (%s)" % [
		kind, joined, worst.jump[0], worst.jump[1], worst.struck[0], worst.struck[1], worst.kink[0], worst.kink[1], worst.slip[0], worst.slip[1]])
	for row: Array in [["jump", JUMPS], ["struck", STRUCK], ["kink", KINKS], ["slip", SLIPS], ["stop", STOPS]]:
		if worst[row[0]][0] > row[1]:
			return "%s of %.4f: %s" % [row[0], worst[row[0]][0], worst[row[0]][1]]
	return ""


## Compares a body whose walk `before` ends in `clip` with one that walks on. How many feet were in the air.
func _goes_on(kind: String, before: Array, clip: Array, told: String, worst: Dictionary) -> int:
	var walks := before.duplicate(true)
	walks[-1][-1] += 2
	var on := Body.new(root, kind)
	var off := Body.new(root, kind)
	var rows := [on.ticks(walks), off.ticks(before + [clip])]
	var ends: int = before[0][1] + before[1][-1]
	var seen: Array[PackedVector3Array] = []
	for tick in ends + 2:
		on.show(rows[0][tick], tick)
		off.show(rows[1][tick], tick)
		if tick >= ends - 1:
			seen.append(on.soles())
			seen.append(off.soles())
	on.free_it()
	off.free_it()
	var swung := 0
	for leg in seen[0].size():
		if seen[1][leg].y < STANDS or seen[3][leg].y < STANDS:
			continue
		swung += 1
		var went := _level(seen[3][leg] - seen[1][leg])
		var would := _level(seen[4][leg] - seen[2][leg])
		var goes := _level(seen[5][leg] - seen[3][leg])
		Body.note(worst.stop, minf(went.length(), would.length()) - goes.dot(would.normalized()), "%s, leg %d" % [told, leg])
	return swung


static func _level(way: Vector3) -> Vector3:
	return Vector3(way.x, 0.0, way.z)


func _watch(kind: String, script: Array, told: String, worst: Dictionary) -> void:
	var body := Body.new(root, kind)
	var bones: Skeleton3D = body.figure.skeleton
	var rows := body.ticks(script)
	var limbs := Body.limbs(body.figure)
	var last := PackedVector3Array()
	var gone := PackedVector3Array()
	var turned: Array[Quaternion] = []
	var stood := PackedVector3Array()
	for tick in rows.size():
		body.show(rows[tick], tick)
		var when := "%s, tick %d (%s)" % [told, tick, rows[tick].phase]
		var now := PackedVector3Array()
		var turns: Array[Quaternion] = []
		for bone in bones.get_bone_count():
			now.append((bones.global_transform * bones.get_bone_global_pose(bone)).origin)
			turns.append(bones.get_bone_pose_rotation(bone))
		var goes := PackedVector3Array()
		# A blow is as quick as it is drawn, and is stopped by what it hits, as a body is by what hits it.
		var since: int = tick - rows[tick].start
		var stopped: bool = rows[tick].phase == "hurt" and (since < 2 or since - rows[tick].held in [0, 1, 2])
		var struck: bool = stopped or rows[tick].phase == "strike" or (rows[tick].phase == "recover" and tick - rows[tick].start < 12) \
				or (rows[tick].phase == "windup" and tick - rows[tick].start > 0.65 * rows[tick].ticks)
		for bone in last.size():
			goes.append(now[bone] - last[bone])
			if not gone.is_empty() and not bone in limbs and not struck:
				Body.note(worst.struck if rows[tick].phase == "hurt" else worst.jump, goes[bone].distance_to(gone[bone]), "%s, %s" % [when, bones.get_bone_name(bone)])
			if bone in limbs:
				Body.note(worst.kink, turns[bone].angle_to(turned[bone]), "%s, %s" % [when, bones.get_bone_name(bone)])
		var soles := body.soles()
		for leg in stood.size():
			if soles[leg].y < STANDS and stood[leg].y < STANDS:
				Body.note(worst.slip, Vector2(soles[leg].x - stood[leg].x, soles[leg].z - stood[leg].z).length(), "%s, %s" % [when, body.ends[leg]])
		last = now
		gone = goes
		turned = turns
		stood = soles
	body.free_it()
