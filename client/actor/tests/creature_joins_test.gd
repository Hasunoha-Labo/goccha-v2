extends SceneTree
## How one motion of every creature body runs into the next (creature_joins.gd), as the combat view
## shows it: no part jumps where one ends, nothing goes through the ground, the drawn body stays
## near its place, and a blow is shown as if nothing had come before it.

const Creature := preload("res://actor/creature_figure.gd")
const Steps := preload("res://actor/creature_steps.gd")
const Bodies := preload("res://actor/creature_bodies.gd")
const Body := preload("res://actor/tests/many_legs_body.gd")
const Probe := preload("res://actor/tests/body_probe.gd")
const Shares := preload("res://actor/tests/shares.gd")
const EnemyRecord := preload("res://actor/tests/enemy_record.gd")
const TICK := 1.0 / 64.0
## A walk, a blow, a walk, a stand, a blow taken, a walk, one more taken and the end:
## [phase, ticks, ticks that have a blow taken stand still].
const SCRIPT := [["idle", 40, 0], ["move", 60, 0], ["windup", 48, 0], ["strike", 6, 0], ["recover", 44, 0], ["move", 40, 0],
	["idle", 40, 0], ["hurt", 10, 4], ["move", 30, 0], ["hurt", 10, 4], ["idle", 10, 0], ["move", 14, 0], ["fallen", 40, 5]]
## What a body may have been at when it winds up: at a walk, just setting off and so furthest behind,
## running on, struck as it set off, thrown back twice, and just turned loose from its last blow.
const BEFORE := [[["move", 60, 0]], [["move", 5, 0]], [["move", 12, 0]], [["move", 24, 0]], [["move", 40, 0], ["idle", 5, 0]],
	[["move", 12, 0], ["hurt", 10, 4]], [["hurt", 10, 4], ["move", 8, 0], ["hurt", 10, 4], ["idle", 2, 0]],
	[["windup", 48, 0], ["strike", 6, 0], ["recover", 44, 0], ["move", 10, 0]],
	[["windup", 48, 0], ["strike", 6, 0], ["recover", 30, 0], ["hurt", 10, 4], ["recover", 2, 0]]]
## How far a body turns as its blow begins [rad], and how quickly the world turns one [rad/s].
const TURNED := 0.5
const TURNS := 6.0
const PACE := 1.7
## Hits in the opening after a blow: with some of the recovery left, two running, one more in what
## the first left, with a tick or two or nothing left of it, and the end, at once and after a hit.
const CAUGHT := [
	[["recover", 14, 0], ["hurt", 10, 4], ["recover", 20, 0], ["idle", 20, 0]],
	[["recover", 8, 0], ["hurt", 10, 4], ["hurt", 10, 4], ["recover", 16, 0], ["idle", 20, 0]],
	[["recover", 8, 0], ["hurt", 10, 4], ["recover", 6, 0], ["hurt", 10, 4], ["recover", 10, 0], ["move", 20, 0]],
	[["recover", 32, 0], ["hurt", 10, 4], ["recover", 1, 0], ["idle", 20, 0]],
	[["recover", 32, 0], ["hurt", 10, 4], ["recover", 2, 0], ["move", 20, 0]],
	[["recover", 32, 0], ["hurt", 10, 4], ["recover", 2, 0], ["windup", 24, 0]],
	[["recover", 42, 0], ["hurt", 10, 4], ["idle", 20, 0]],
	[["recover", 14, 0], ["fallen", 40, 5]],
	[["recover", 8, 0], ["hurt", 10, 4], ["recover", 6, 0], ["fallen", 40, 5]],
]
## The most any part may change its pace by in a tick as a motion takes over, the blows it takes
## and its fall apart [m a tick].
const JUMPS := {
	"iron_beetle": Vector2(0.095, 0.075), "cave_bat": Vector2(0.04, 0.07), "shadow_hound": Vector2(0.09, 0.085),
	"slime": Vector2(0.045, 0.05), "lantern_wisp": Vector2(0.075, 0.1), "lizard_lancer": Vector2(0.095, 0.125),
	"crypt_guardian": Vector2(0.09, 0.09),
	"frost_golem": Vector2(0.095, 0.095), "thorn_spriggan": Vector2(0.095, 0.095), "steppe_harpy": Vector2(0.095, 0.095),
	"cave_spider": Vector2(0.095, 0.125), "dune_scorpion": Vector2(0.095, 0.125), "reef_crab": Vector2(0.095, 0.125),
	"chest_mimic": Vector2(0.095, 0.125),
}
## The same for a body caught in its opening, whose recovery then runs the faster the less is left of
## it: as any motion takes over, as it is struck, and as it goes back into its recovery.
const CAUGHT_JUMPS := Vector3(0.065, 0.145, 0.06)
## How deep any part may be in the ground, how far a body may be drawn off its place, and how close
## two frame rates keep [m].
const SUNK := 0.018
const OFF := 0.237
const SAME := 0.006
## How far what is not a leg may be from where nothing had come before, in a wind-up and in its blow, of a body with a
## `gait` that the world turns as it winds up: it stands where its feet have stepped round to, and its weight is over
## those that carry it [m]. Measured: 0.055 and 0.031.
const ON_ITS_FEET := Vector2(0.06, 0.035)

## The blows of the kinds the world holds, the slowest first [ticks].
var blows := EnemyRecord.blows()


func _initialize() -> void:
	_run.call_deferred()


static func bodies() -> Array:
	return Bodies.ROWS.keys()


func _run() -> void:
	Shares.run(self, _trial)


func _trial(kind: String) -> String:
	for check: Callable in [_nothing_jumps_or_sinks, _nothing_jumps_when_caught, _a_struck_start_stays_near, _a_blow_is_the_worlds, _any_frame_rate_shows_the_same]:
		var failure: String = check.call(kind)
		if failure != "":
			return "%s: %s" % [check.get_method(), failure]
	return ""


func _body(kind: String) -> Node3D:
	var body: Node3D = Creature.new(kind, 0)
	root.add_child(body)
	return body


## One row a tick: {phase, start, progress, span, at}. The walk after a blow taken goes aside.
func _ticks(body: Node3D, script: Array) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	var at := Vector3.ZERO
	var heading := 0.4
	var wanted := heading
	for part: Array in script:
		var start := out.size()
		if out.size() > 200 and part[0] == "move":
			wanted = 1.2
		var span: float = body.fall_seconds if part[0] == "fallen" else part[1] * TICK
		for i: int in part[1]:
			heading = move_toward(heading, wanted, TURNS * TICK)
			if part[0] == "move":
				at += Vector3(sin(heading), 0.0, cos(heading)) * PACE * TICK
			out.append({"phase": part[0], "start": start, "ticks": part[1], "held": part[2], "span": span, "at": at, "heading": heading})
	return out


func _show(body: Node3D, row: Dictionary, tick: float) -> void:
	var timed: bool = not row.phase in ["idle", "move"]
	var held: float = row.held * TICK
	var progress := clampf(((tick - row.start) * TICK - held) / (row.span - held), 0.0, 1.0) if timed else 0.0
	body.present(row.at, EnemyRecord.told({"phase": row.phase, "heading": row.heading, "phase_start_tick": row.start,
			"phase_end_tick": row.start + row.ticks if timed and row.phase != "fallen" else 0}, body.kind), progress,
			row.span if timed else 0.0, tick * TICK, {"push": Vector3(0.3, 0.0, -0.9).normalized(), "scale": 1.0})


func _places(body: Node3D) -> PackedVector3Array:
	var out := PackedVector3Array()
	for bone in body.skeleton.get_bone_count():
		out.append(body.skeleton.global_transform * body.skeleton.get_bone_global_pose(bone).origin)
	return out


func _nothing_jumps_or_sinks(kind: String) -> String:
	var limit: Vector2 = JUMPS[kind]
	return _keeps_to(kind, [SCRIPT], Vector3(limit.x, limit.y, 0.0))


## The same for a body hit in the opening after its blow, on its way back into the recovery too.
func _nothing_jumps_when_caught(kind: String) -> String:
	return _keeps_to(kind, CAUGHT.map(func(rest: Array) -> Array:
		return [["idle", 40, 0], ["windup", 48, 0], ["strike", 6, 0]] + rest), CAUGHT_JUMPS)


func _keeps_to(kind: String, scripts: Array, limit: Vector3) -> String:
	var body := _body(kind)
	var corners := Probe.corners(body.skeleton)
	body.free()
	var most := Vector3.ZERO
	var where: Array[String] = ["", "", ""]
	var sunk := 0.0
	for script: Array in scripts:
		var seen := _watched(kind, script, corners)
		sunk = maxf(sunk, seen.sunk)
		for part in 3:
			if seen.most[part] > most[part]:
				most[part] = seen.most[part]
				where[part] = "%s in %s" % [seen.where[part], script]
	print("%s: a part changes pace by %.3f m a tick at most, %.3f as it is struck, %.3f back in its recovery; %.3f m in the ground" % [
		kind, most.x, most.y, most.z, sunk])
	for part in 3:
		if most[part] > limit[part]:
			return "a part jumps by %.3f m: %s" % [most[part], where[part]]
	return "it goes %.3f m into the ground" % sunk if sunk > SUNK else ""


## How suddenly the parts of the body change pace as one motion takes over from another, as it is
## struck and as it goes back into its recovery, where, and how deep it gets in the ground.
func _watched(kind: String, script: Array, corners: Array[Dictionary]) -> Dictionary:
	var body := _body(kind)
	var last := PackedVector3Array()
	var pace := PackedVector3Array()
	var most := Vector3.ZERO
	var where: Array[String] = ["", "", ""]
	var sunk := 0.0
	var before := ""
	# How a limp body falls is not told here (fall_test.gd).
	var ticks := _ticks(body, script.filter(func(part: Array) -> bool: return part[0] != "fallen" or not body.falls_limp()))
	for tick in ticks.size():
		var row := ticks[tick]
		if tick > 0 and ticks[tick - 1].start != row.start:
			before = ticks[tick - 1].phase
		_show(body, row, tick)
		var now := _places(body)
		var gone := PackedVector3Array()
		for bone in last.size():
			gone.append(now[bone] - last[bone])
		# A blow passes into its next part as the world has it, and a hitstop stops what it stops.
		var into: int = tick - row.start - (row.held + 1 if row.held > 0 else 0)
		var resumed: bool = row.phase == "recover" and before == "hurt"
		if into in [0, 1] and tick > 1 and (resumed or not row.phase in ["strike", "recover"]):
			var part := 2 if resumed else (1 if row.phase in ["hurt", "fallen"] else 0)
			for bone in gone.size():
				var jump := gone[bone].distance_to(pace[bone])
				if jump > most[part]:
					most[part] = jump
					where[part] = "%s of %s, tick %d" % [body.skeleton.get_bone_name(bone), row.phase, tick]
		pace = gone
		last = now
		if tick % 2 == 0:
			sunk = Probe.depth(body.skeleton, corners, sunk)[0]
	body.free()
	return {"most": most, "where": where, "sunk": sunk}


## Struck at any moment of a start, and once more as it goes on, a body is still drawn near its place.
## It stands long enough for a full start, and goes on until it has caught up again.
func _a_struck_start_stays_near(kind: String) -> String:
	var most := 0.0
	var when := ""
	for first in range(1, 41):
		for again: int in [0, 6, 10, 16] if first % 3 == 0 else [0]:
			var body := _body(kind)
			var ticks := _ticks(body, [["idle", 20, 0], ["move", first, 0], ["hurt", 10, 4]]
					+ ([["move", again, 0], ["hurt", 10, 4]] if again > 0 else []) + [["move", 24, 0]])
			for tick in ticks.size():
				_show(body, ticks[tick], tick)
				var off := _apart(body, body)
				if off > most:
					most = off
					when = "struck %d ticks into its start and %d into the next, tick %d" % [first, again, tick]
			body.free()
	print("%s: at most %.3f m off its place (%s)" % [kind, most, when])
	return "drawn %.3f m off its place, %s" % [most, when] if most > OFF else ""


## However the body came to it, from the hold of its windup to the end of its recovery it is posed,
## placed and turned as one that stood there all along; and it is never drawn far from its place on
## the way.
func _a_blow_is_the_worlds(kind: String) -> String:
	var furthest := 0.0
	var late := 0.0
	for before: Array in BEFORE:
		for blow: Array in blows:
			var body := _body(kind)
			var stood := _body(kind)
			var ticks := _ticks(body, [["idle", 40, 0]] + before + [["windup", blow[0], 0], ["strike", blow[1], 0], ["recover", blow[2], 0]])
			var begins: int = ticks.size() - blow[0] - blow[1] - blow[2]
			for tick in ticks.size():
				var row := ticks[tick]
				if tick >= begins:
					row.heading += minf((tick - begins + 1) * TURNS * TICK, TURNED)
				_show(body, row, tick)
				if row.phase in ["idle", "move", "hurt"]:
					furthest = maxf(furthest, _apart(body, body))
				if tick < begins:
					continue
				_show(stood, row, tick)
				# Its feet have come round after it by then, however soon it holds: both, and for a body on two legs the
				# one that was in the air as it stopped before that.
				var steps := 3.0 if Bodies.ROWS[kind].get("rounds", false) else 2.0
				if row.phase == "windup" and (tick - begins) * TICK < maxf(row.span * Creature.DRAW_END, TURNED / TURNS + steps * Steps.SWING + TICK):
					late = maxf(late, _apart(body, stood._model))
					continue
				var failure := _differs(body, stood) if body._gait == null and not body._turning.is_askew() \
						else _strikes_elsewhere(body, stood, ON_ITS_FEET.x if row.phase == "windup" else ON_ITS_FEET.y)
				if failure != "":
					return "%s, then a windup of %d ticks: tick %d (%s) %s" % [before, blow[0], tick - begins, row.phase, failure]
			body.free()
			stood.free()
	print("%s: at most %.3f m off its place, %.3f as it begins to wind up, and none from its hold on" % [kind, furthest, late])
	if late < 0.1:
		return "no windup began with the body off its place"
	return "drawn %.3f m off its place" % maxf(furthest, late) if maxf(furthest, late) > OFF else ""


## How far a body is drawn from `other` across the ground.
func _apart(body: Node3D, other: Node3D) -> float:
	var off: Vector3 = body._model.global_position - other.global_position
	return Vector2(off.x, off.z).length()


func _differs(body: Node3D, stood: Node3D) -> String:
	if not body.global_transform.is_equal_approx(stood.global_transform) \
			or not body._model.transform.is_equal_approx(stood._model.transform):
		return "is drawn off its place"
	var one := Probe.bones(body.skeleton)
	var other := Probe.bones(stood.skeleton)
	for bone in one.size():
		if not one[bone].is_equal_approx(other[bone]):
			return "shows %s elsewhere" % body.skeleton.get_bone_name(bone)
	return ""


## Whether anything but a leg is further than so from where it is in `stood`. Of two legs only one that is still askew
## may be, for its blow has the other in the air: that one strikes.
func _strikes_elsewhere(body: Node3D, stood: Node3D, most: float) -> String:
	var limbs := Body.limbs(body) if body._gait != null else PackedInt32Array()
	if body._gait == null:
		for leg in 2:
			if body._turning.skew[leg] != 0.0:
				limbs.append_array(body._weight._legs[leg] + body._weight._foot_trees[leg])
	for bone: int in body.skeleton.get_bone_count():
		var off: float = (body.skeleton.global_transform * body.skeleton.get_bone_global_pose(bone)).origin \
				.distance_to((stood.skeleton.global_transform * stood.skeleton.get_bone_global_pose(bone)).origin)
		if not bone in limbs and off > most:
			return "shows %s %.3f m elsewhere" % [body.skeleton.get_bone_name(bone), off]
	return ""


## Four frames a tick, the world still between them, or one.
func _any_frame_rate_shows_the_same(kind: String) -> String:
	for script: Array in [SCRIPT.slice(0, -1), [["windup", 48, 0], ["strike", 6, 0]] + CAUGHT[2]]:
		var failure := _shows_the_same(kind, script)
		if failure != "":
			return failure
	return ""


func _shows_the_same(kind: String, script: Array) -> String:
	var normal := _body(kind)
	var slowed := _body(kind)
	var ticks := _ticks(normal, script)
	for tick in ticks.size():
		_show(normal, ticks[tick], tick)
		if tick > 0:
			for quarter in 3:
				_show(slowed, ticks[tick - 1], tick - 0.75 + 0.25 * quarter)
		_show(slowed, ticks[tick], tick)
		# A second look at the same moment, as after the cues of a frame, moves nothing on.
		_show(slowed, ticks[tick], tick)
		var one := _places(normal)
		var other := _places(slowed)
		for bone in one.size():
			if one[bone].distance_to(other[bone]) > SAME:
				return "tick %d (%s) has %s %.4f m elsewhere when slowed" % [tick, ticks[tick].phase,
					normal.skeleton.get_bone_name(bone), one[bone].distance_to(other[bone])]
	normal.free()
	slowed.free()
	return ""
