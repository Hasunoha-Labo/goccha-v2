extends SceneTree
## Every body on many legs over the ground, as drawn: at any pace, way and turn, at starts, stops and gestures no
## foot slides or sinks, none is up beside another for long, no knee jerks and no part of it goes into the ground.

const Body := preload("res://actor/tests/many_legs_body.gd")
const TICK := 1.0 / 64.0
## A sole lower than this stands [m].
const STANDS := 0.004
## How far a standing foot may go in a tick and in all while it stands, how deep any part may be [m].
const SLIPS := 0.003
const DRIFTS := 0.012
const SUNK := 0.012
## How much a knee may change its pace by in a tick [m a tick]. Feet lifted as high in short swings as in long ones
## have it at 0.16.
const JERKS := 0.13
## In what share of the ticks two feet beside each other may be up, for one that would be dragged.
const BOTH := 0.01
## The paces a body goes at, the last the fastest the world has any creature walk [m/s]; the ways it goes, off
## the one it faces, any of them up to a walk and ahead at a run; and the turns [rad/s].
const PACES := [0.12, 0.3, 0.55, 0.9, 1.3, 1.7, 2.4]
const WALKS := 0.9
const WAYS := [0.0, 0.8, 1.5708, 2.4, PI, -1.5708]
const AHEAD := [0.0, 0.15, 0.35, -0.35, -0.15, 0.25]
const TURNS := [0.0, 1.2, -2.2]


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	for kind in Body.kinds():
		# The beetle goes no faster than this (enemies.json).
		var paces: Array = PACES if Body.Bodies.ROWS[kind].get("gait", false) else PACES.slice(0, 5)
		var worst := {"slip": [0.0, ""], "drift": [0.0, ""], "sunk": [0.0, ""], "jerk": [0.0, ""]}
		var both := Vector2i.ZERO
		var count := 0
		for i in paces.size():
			for k in WAYS.size():
				# Each pace with each way, and with each pair the next of the turns.
				var pace: float = paces[i]
				var way: float = WAYS[k] if pace <= WALKS else AHEAD[k]
				var turn: float = TURNS[(i + k) % 3]
				var script := [["idle", 20 + 13 * k], ["move", 70, pace, turn, way], ["idle", 8 + 9 * i], ["move", 40, paces[(i + 3) % paces.size()], 0.0, 0.0], ["idle", 40, 0.0, turn]]
				both += _walked(kind, script, "%.2f m/s, %.2f aside, turning %.1f" % [pace, way, turn], worst)
				count += 1
		print("%s: in %d walks a standing foot slips %.4f m a tick and %.4f in all, %.4f m of it is in the ground, a knee changes pace by %.3f m a tick, two feet beside each other are up in %d of %d ticks" % [
			kind, count, worst.slip[0], worst.drift[0], worst.sunk[0], worst.jerk[0], both.x, both.y])
		for row: Array in [["slip", SLIPS], ["drift", DRIFTS], ["sunk", SUNK], ["jerk", JERKS]]:
			if worst[row[0]][0] > row[1]:
				_fail("%s: %s %.4f m: %s" % [kind, row[0], worst[row[0]][0], worst[row[0]][1]])
				return
		if both.x > both.y * BOTH:
			_fail("%s: two feet beside each other are up in %d of %d ticks" % [kind, both.x, both.y])
			return
	print("GOCCHA_TEST_OK")
	quit()


func _fail(what: String) -> void:
	push_error(what)
	quit(1)


## In how many ticks two feet beside each other are up, and of how many.
func _walked(kind: String, script: Array, told: String, worst: Dictionary) -> Vector2i:
	var body := Body.new(root, kind)
	var rows := body.ticks(script)
	var last := PackedVector3Array()
	var from := PackedVector3Array()
	var knees := PackedVector3Array()
	var paces := PackedVector3Array()
	var pairs := body.ends.size() / 2
	var both := 0
	for tick in rows.size():
		body.show(rows[tick], tick)
		var soles := body.soles()
		if from.is_empty():
			from = soles.duplicate()
		var beside := false
		var bent := PackedVector3Array()
		for leg in soles.size():
			bent.append(body.place(body.ends[leg]).origin)
			if tick == 0:
				paces.append(Vector3.ZERO)
				continue
			var pace := bent[leg] - knees[leg]
			if tick > 1:
				Body.note(worst.jerk, pace.distance_to(paces[leg]), "%s, tick %d (%s), %s" % [told, tick, rows[tick].phase, body.ends[leg]])
			paces[leg] = pace
		knees = bent
		for leg in soles.size():
			var when := "%s, tick %d (%s), %s" % [told, tick, rows[tick].phase, body.ends[leg]]
			if soles[leg].y < STANDS and not last.is_empty() and last[leg].y < STANDS:
				var way := soles[leg] - last[leg]
				Body.note(worst.slip, Vector2(way.x, way.z).length(), when)
				var gone := soles[leg] - from[leg]
				Body.note(worst.drift, Vector2(gone.x, gone.z).length(), when)
			else:
				from[leg] = soles[leg]
			if leg % pairs > 0 and minf(soles[leg].y, soles[leg - 1].y) > 0.01:
				beside = true
		both += int(beside)
		if tick % 3 == 0:
			var deep := body.deepest()
			Body.note(worst.sunk, deep[0], "%s, tick %d, %s" % [told, tick, deep[1]])
		last = soles
	body.free_it()
	return Vector2i(both, rows.size())
