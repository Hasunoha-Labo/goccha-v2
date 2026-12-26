extends "res://actor/tests/struck_sway_test.gd"
## How the hero's upper body leans with a change of speed (pace_lean.gd): with it, never far, gone
## once the speed holds, the same at any frame rate, and beside a blow taken or dealt at any moment
## of a walk that starts, stops and turns about, with every weapon, without a jump.

const PaceLean := preload("res://actor/pace_lean.gd")
const WALK := 2.4
const RAMP := 6.0
## [the way it wants to go, ticks]: from a stand to a walk, to a stand, about, and to a stand.
const COURSE := [[0, 8], [1, 44], [0, 44], [1, 30], [-1, 70], [0, 40]]
## How far it leans while the speed changes, and the most it ever does [rad].
const LEANS := Vector2(0.08, 0.13)
## The lean alone changes a part's pace by no more than this in a tick [m].
const SMOOTH := 0.008
## A pose that changes at once, as the first of a blow does, takes what leans along: this much of it.
const WITH_IT := 0.2


## The hero with each weapon, and with none.
static func bodies() -> Array:
	return [""] + Array(CombatGear.weapon_keys())


func _run() -> void:
	_find_hardest()
	Shares.run(self, _trial)


## What has nothing to do with a weapon is tried once, with none.
func _trial(weapon: String) -> String:
	if weapon != "":
		return _adds_to_a_blow(weapon)
	var failures := PackedStringArray()
	for check: Callable in [_leans_with_the_speed, _is_the_same_at_any_frame_rate, _a_wall_and_a_warp_do_not_throw_it, _keeps_its_blow_true, _adds_to_a_blow.bind(weapon)]:
		var failure: String = check.call()
		if failure != "":
			failures.append("%s: %s" % [check.get_method(), failure])
	return "\n".join(failures)


## What the world would report of COURSE, tick by tick: {speed, at, heading}.
func _walk() -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	var speed := 0.0
	var at := 0.0
	var heading := 0.0
	for part: Array in COURSE:
		for i: int in part[1]:
			speed = move_toward(speed, part[0] * WALK, RAMP / TPS)
			at += speed / TPS
			if absf(speed) > WALK * 0.05:
				heading = 0.0 if speed > 0.0 else PI
			out.append({"speed": Vector2(0.0, speed), "at": Vector3(0.0, 0.0, at), "heading": heading})
	return out


func _lean() -> PaceLean:
	return PaceLean.new(RAMP, TPS)


func _leans_with_the_speed() -> String:
	var walk := _walk()
	var lean := _lean()
	var most := 0.0
	var held := 0
	var changing := 0
	for tick in walk.size():
		lean.observe(tick, walk[tick].speed, {}, null)
		var shown := lean.at(tick).z
		var change: float = walk[tick].speed.y - walk[maxi(tick - 1, 0)].speed.y
		changing = changing + 1 if change != 0.0 else 0
		held = held + 1 if change == 0.0 else 0
		most = maxf(most, absf(shown))
		if changing >= 12 and (shown * signf(change) < LEANS.x):
			return "%.3f rad after %d ticks of getting %s, tick %d" % [shown, changing, "faster" if change > 0.0 else "slower", tick]
		if held >= 32 and absf(shown) > 0.002:
			return "still %.4f rad %d ticks after the speed held, tick %d" % [shown, held, tick]
	print("leans %.3f rad at most" % most)
	return "%.3f rad" % most if most > LEANS.y else ""


func _is_the_same_at_any_frame_rate() -> String:
	var walk := _walk()
	var fine := _lean()
	var each: Array[Vector3] = []
	for tick in walk.size():
		fine.observe(tick, walk[tick].speed, {}, null)
		each.append(fine.at(tick))
	var worst := 0.0
	for step in range(2, 7):
		var coarse := _lean()
		for tick in range(0, walk.size(), step):
			coarse.observe(tick, walk[tick].speed, {}, null)
			# Seen again while paused, it stays as it is.
			coarse.observe(tick, Vector2.ZERO, {}, null)
			worst = maxf(worst, coarse.at(tick).distance_to(each[tick]))
	print("%.4f rad apart at any frame rate" % worst)
	return "%.4f rad apart" % worst if worst > 0.012 else ""


func _a_wall_and_a_warp_do_not_throw_it() -> String:
	var lean := _lean()
	var most := 0.0
	# Met in the middle of a journey it already walks.
	for tick in range(5000, 5080):
		lean.observe(tick, Vector2(0.0, WALK if tick < 5030 else 0.0), {}, null)
		most = maxf(most, lean.at(tick).length())
	return "%.3f rad" % most if most > 0.03 else ""


## Its own blow lands where it would without the lean.
func _keeps_its_blow_true() -> String:
	var walk := _walk()
	for windup: int in [10, 16, 20]:
		for raised in range(4, 150, 7):
			var lean := _lean()
			for tick in raised + windup + 7:
				var row := {"phase": "idle", "phase_end_tick": 0}
				if tick >= raised:
					row = {"phase": "windup" if tick < raised + windup else "strike", "phase_end_tick": raised + windup}
				lean.observe(tick, walk[tick].speed, row, null)
				if tick >= raised + windup and lean.at(tick).length() > 0.0001:
					return "%.4f rad as a blow lands, raised at %d" % [lean.at(tick).length(), raised]
	return ""


## Four of the hero: with neither, with either and with both. With both, no part of the body changes
## its pace by more than with each added up, and a little for the parts turning each other's way.
func _adds_to_a_blow(weapon: String) -> String:
	var worst := {"lean": [0.0, ""], "over": [0.0, ""]}
	var kick := _kick(HERO)
	var own: Array = EnemyRecord.wielded(weapon) if weapon != "" else [16, 6, 28]
	for struck in range(8, 200, 12):
		for begins: int in [-1000, struck - own[0] - own[1] - 4, struck - own[0] + 3, struck - 3, struck + 14]:
			if begins < 0 and begins != -1000:
				continue
			var seen := _beside(weapon, own, begins, struck)
			var what := "%s, struck at %d, own blow at %d" % [weapon, struck, begins]
			if seen.lean > worst.lean[0]:
				worst.lean = [seen.lean, what]
			if seen.over > worst.over[0]:
				worst.over = [seen.over, what]
	print("the lean alone changes a part's pace by %.4f m a tick at most (%s); beside a blow, which kicks it by %.4f, by %.4f more than both (%s)" % [
			worst.lean[0], worst.lean[1], kick, worst.over[0], worst.over[1]])
	if worst.lean[0] > SMOOTH:
		return "the lean jumps by %.4f m: %s" % worst.lean
	return "a part jumps by %.4f m more: %s" % worst.over if worst.over[0] > kick * 0.25 else ""


func _beside(weapon: String, own: Array, begins: int, struck: int) -> Dictionary:
	var bodies: Array[Node3D] = []
	for i in 4:
		bodies.append(_body(HERO))
		bodies[-1].wear({"hand": weapon, "body": ""})
	var walk := _walk()
	var lean := _lean()
	var sways := [StruckSway.new(), StruckSway.new()]
	var ends: int = begins + own[0] + own[1] + own[2]
	var offs: Array = [[], [], [], []]
	var out := {"lean": 0.0, "over": 0.0}
	# In a blow of its own it does not turn.
	for tick in range(maxi(begins, 0), mini(begins + own[0] + own[1], walk.size())):
		walk[tick].heading = walk[begins].heading
	for tick in range(maxi(0, mini(struck, begins if begins > 0 else struck) - 40), mini(struck + LASTS_TICKS + 4, walk.size())):
		var row := {"phase": "move", "start": tick, "ticks": 1, "held": 0.0, "at": walk[tick].at, "heading": walk[tick].heading}
		if tick >= begins and tick < ends:
			var into := tick - begins
			for part: Array in [["windup", 0, own[0]], ["strike", own[0], own[1]], ["recover", own[0] + own[1], own[2]]]:
				if into >= part[1] and into < part[1] + part[2]:
					row.merge({"phase": part[0], "start": begins + part[1], "ticks": part[2]}, true)
		elif tick >= struck and tick < struck + 10:
			row.merge({"phase": "hurt", "start": struck, "ticks": 10, "held": HELD}, true)
		if tick == struck:
			for sway: StruckSway in sways:
				sway.take(tick, _blow(1.0 + struck, _hardest[HERO]), 1.0)
				sway.stop(tick, HELD)
		lean.observe(tick, walk[tick].speed, {"phase": row.phase, "phase_end_tick": row.start + row.ticks}, sways[0])
		var stand: Array[PackedVector3Array] = []
		for i in 4:
			bodies[i].lean = lean.at(tick) if i % 2 == 1 else Vector3.ZERO
			_pose(bodies[i], row, tick, sways[i / 2 - 1] if i >= 2 and tick >= struck else null)
			stand.append(_places(bodies[i]))
		var jerks: Array[PackedFloat32Array] = []
		for i in 4:
			var off := PackedVector3Array()
			for bone in stand[0].size():
				off.append(stand[i][bone] - (stand[0][bone] if i > 0 else row.at as Vector3))
			offs[i].append(off)
			var jerk := PackedFloat32Array()
			if offs[i].size() > 2:
				for bone in off.size():
					jerk.append((off[bone] - 2.0 * offs[i][-2][bone] + offs[i][-3][bone]).length())
			jerks.append(jerk)
		for bone in jerks[0].size():
			var own_jerk := WITH_IT * jerks[0][bone]
			out.lean = maxf(out.lean, jerks[1][bone] - own_jerk)
			out.over = maxf(out.over, jerks[3][bone] - jerks[1][bone] - jerks[2][bone] - own_jerk)
	for body in bodies:
		body.free()
	return out
