extends SceneTree
## The feet of every many-legged body the world holds, as it turns the way content has it turn (#136):
## they hold the ground and step after it, on the spot, in a wind-up and in a walk, by any angle and at
## any frame rate, and stand square again once it has come round.

const Creature := preload("res://actor/creature_figure.gd")
const EnemyRecord := preload("res://actor/tests/enemy_record.gd")
const TICK := 1.0 / 64.0
const SEED := 136
const ANGLES := 24
## The tick it begins to turn at, and one by which it has long come round.
const BEGINS := 40
const ENDS := 130
const PACE := 1.3
## The ticks per frame tested: 128, 64, 32, 21.3, 16 and 10.7 Hz (including 21 Hz and below, #409 R4).
const FRAMES := [0.5, 1.0, 2.0, 3.0, 4.0, 6.0]
## A foot no higher than this over the lowest it stands at rest is on the ground [m].
const DOWN := 0.006
## The furthest a foot may slide while it stays down [m].
const SLIDES := {"idle": 0.015, "windup": 0.015, "move": 0.015}
const SINKS := 0.002


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	var dice := RandomNumberGenerator.new()
	dice.seed = SEED
	var turned := 0
	for kind in EnemyRecord.ids():
		var row: Dictionary = EnemyRecord.of(kind)
		if row.turning == null or Creature.Bodies.ROWS[kind].planted.is_empty():
			continue
		var most := {}
		for phase: String in SLIDES:
			for i in ANGLES:
				var angle := PI if i < FRAMES.size() else dice.randf_range(-PI, PI)
				var frame: float = FRAMES[i % FRAMES.size()]
				var seen := _turn(kind, phase, angle, frame, row.turning)
				turned += 1
				most[phase] = maxf(most.get(phase, 0.0), seen.slid)
				var failure := ""
				if seen.slid > SLIDES[phase]:
					failure = "a foot slides %.4f m" % seen.slid
				elif seen.sunk > SINKS:
					failure = "a foot goes %.4f m into the ground" % seen.sunk
				# A blow may land in the very tick it has come round.
				elif seen.askew and phase != "windup":
					failure = "its feet stay askew"
				elif seen.steps < floori(absf(angle)):
					failure = "it takes %d steps" % seen.steps
				if failure != "":
					push_error("%s, %s, turning by %.2f in frames of %.1f ticks: %s" % [kind, phase, angle, frame, failure])
					quit(1)
					return
		print("%s: a foot on the ground slides at most %s m" % [kind, most])
	if turned == 0:
		push_error("no body turned")
		quit(1)
		return
	print("GOCCHA_TEST_OK")
	quit()


## {slid, sunk, askew, steps}: the furthest a foot slides while it stays down, the deepest one goes in,
## whether they are left askew, and how often a foot is lifted, over a turn by `angle`.
func _turn(kind: String, phase: String, angle: float, frame: float, turning: Dictionary) -> Dictionary:
	var body := Creature.new(kind, 1)
	root.add_child(body)
	var fastest := deg_to_rad(turning.degrees_per_second)
	var gains := deg_to_rad(turning.degrees_per_second_squared)
	var windup: float = EnemyRecord.of(kind).attack.windup_ticks
	var at := Vector3.ZERO
	var come := 0.0
	var spin := 0.0
	var slid := {}
	var last: Array[Vector3] = []
	var lifts := PackedFloat32Array()
	var out := {"slid": 0.0, "sunk": 0.0, "askew": true, "steps": 0}
	var low := INF
	var stride := maxi(roundi(frame), 1)
	for tick in ENDS:
		var now := phase if tick >= BEGINS else "idle"
		if phase == "windup" and tick >= BEGINS + windup:
			break
		if tick >= BEGINS:
			spin = minf(minf(spin + gains * TICK, fastest), sqrt(maxf(2.0 * gains * (absf(angle) - come), 0.0)))
			come = minf(come + spin * TICK, absf(angle))
		var heading := come * signf(angle)
		if now == "move":
			at += Vector3(sin(heading), 0.0, cos(heading)) * PACE * (0.5 + 0.5 * cos(absf(angle) - come)) * TICK
		if frame > 1.0 and tick % stride != 0:
			continue
		for part in maxi(roundi(1.0 / frame), 1):
			var clock := (tick + part * frame) * TICK
			var span := windup * TICK if now == "windup" else 0.0
			var progress := (clock - BEGINS * TICK) / span if span > 0.0 else 0.0
			body.present(at, EnemyRecord.told({"phase": now, "heading": heading, "phase_start_tick": BEGINS if tick >= BEGINS else 0,
					"phase_end_tick": 0}, kind), progress, span, clock)
			var feet: Array[Vector3] = []
			for foot: Vector3 in body._feet():
				feet.append(body.global_transform * foot)
			var lifted := PackedFloat32Array()
			if body._gait != null:
				for i in feet.size():
					lifted.append(body._gait._taken[i] + (0.0 if body._gait._is_down(i) else 0.5))
			for i in feet.size():
				if tick < BEGINS:
					low = minf(low, feet[i].y)
					continue
				out.sunk = maxf(out.sunk, low - feet[i].y)
				var stepped := body._gait != null and not lifts.is_empty() and (lifted[i] != lifts[i] or lifted[i] != floorf(lifted[i]))
				if not stepped and feet[i].y - low < DOWN and last[i].y - low < DOWN:
					slid[i] = slid.get(i, 0.0) + Vector2(feet[i].x - last[i].x, feet[i].z - last[i].z).length()
					out.slid = maxf(out.slid, slid[i])
				else:
					if body._gait != null and not lifts.is_empty():
						out.steps += maxi(int(floorf(lifted[i]) - floorf(lifts[i])), 0)
					else:
						out.steps += int(last[i].y - low < DOWN)
					slid[i] = 0.0
			last = feet
			lifts = lifted
	if body._gait != null:
		out.askew = false
		if phase == "idle":
			var into := body.global_transform.affine_inverse()
			for i in body._homes.size():
				var off := into * body._gait._to[i] - body._homes[i]
				if Vector2(off.x, off.z).length() > Creature.ManyLegs.NEAR + 0.005:
					out.askew = true
	else:
		out.askew = body._turning.is_askew()
	body.free()
	return out
