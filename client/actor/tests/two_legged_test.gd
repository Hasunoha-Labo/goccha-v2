extends SceneTree
## What creature_bodies.gd offers a body with knees as a person's and something in its hand, over
## generated lunges, blows and falls. No kind uses it yet, so a body is made up of the lancer's: the
## feet of one that steps stay where they stand through its attack, its knees bend the way the row says,
## its blow is that of what it holds, that falls with it and is back in its hand once it stands, and one
## that creeps never stands still before it strikes.

const Creature := preload("res://actor/creature_figure.gd")
const Bodies := preload("res://actor/creature_bodies.gd")
const Blow := preload("res://actor/fall_blow.gd")
const FallGround := preload("res://actor/fall_ground.gd")
const StruckSway := preload("res://actor/struck_sway.gd")
const LIKE := "lizard_lancer"
const KIND := "two_legged"
const FEET := ["foot_l", "foot_r"]
const SWORD := "res://assets/v2/props/sword.glb"
const GRIP := Vector3(0.0, 0.09375, 0.0)
const TIP := Vector3(0.0, 0.8, 0.0)
const TICK := 1.0 / 64.0
## The limits of creature_figure_test.gd [m].
const SKATE := 0.02
const TOUCH := 0.1
## No part of one that is felled goes further into the ground [m] (fall_test.gd).
const SUNK := 0.005
const SEED := 257
const TIMES := 12
## How far a leg that is all but straight may be bent the other way [m].
const STRAIGHT := 0.004
## The longest lunge the feet are held to, in lengths of a leg.
const LUNGE := 1.2

var _rng := RandomNumberGenerator.new()


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	for check: Callable in [_feet_stay_in_a_lunge, _knees_keep_their_side, _rows_agree_with_clips, _knees_bend_as_told, _strikes_with_what_it_holds, _falls_with_what_it_holds, _creeps]:
		_rng.seed = SEED
		var failure: String = check.call()
		if failure != "":
			push_error("%s: %s" % [check.get_method(), failure])
			quit(1)
			return
	print("GOCCHA_TEST_OK")
	quit()


func _body(more := {}) -> Node3D:
	var row: Dictionary = Bodies.row(LIKE).duplicate(true)
	row.merge({"steps": [0, 1], "gear": {"weapon": {"model": SWORD, "grip": GRIP, "held": true}}, "tip": TIP,
		"horn": 0.5, "depth": 0.15, "fall": "limp", "death": "", "lies": 0.2}, true)
	row.weight.knees = "ahead"
	row.merge(more, true)
	var body: Node3D = Creature.new(KIND, 1, row)
	root.add_child(body)
	return body


## The lowest corner of what it holds, and where its grip is.
func _sword(body: Node3D) -> Dictionary:
	var thing: Node3D = body.skeleton.get_node("Attach_weapon/Thing")
	var low := INF
	for mesh: MeshInstance3D in thing.find_children("*", "MeshInstance3D", true, false):
		for i in 8:
			low = minf(low, (mesh.global_transform * mesh.get_aabb().get_endpoint(i)).y)
	return {"low": low, "grip": thing.global_transform * GRIP, "tip": thing.global_transform * TIP}


func _show(body: Node3D, phase: String, at: int, ticks: int, start: int, reach: float, target: Vector3) -> void:
	var row := {"phase": phase, "heading": 0.0, "phase_start_tick": start, "phase_end_tick": start + ticks}
	if phase == "windup":
		row.tell = {"near": 0, "near_half": 200, "far": 900, "far_half": 260, "reach": roundi(reach * GocchaExplore.UNITS_PER_TILE), "rush_ticks": 0}
	body.present(Vector3.ZERO, row, float(at) / ticks, ticks * TICK, (start + at) * TICK, {}, target, target, Vector2(PI, PI))


## How far a foot goes along the ground while it is on it, against a twin that strikes from where it
## stands, and how far the body is carried.
func _slid(more: Dictionary, course: Array, reach: float, target: Vector3) -> Dictionary:
	var body := _body(more)
	var twin := _body(more.merged({"horn": 0.0}, true))
	var out := {"slid": 0.0, "carried": 0.0}
	var was := {}
	var slid := {}
	var start := 0
	for part: Array in course:
		for at: int in part[1]:
			_show(body, part[0], at, part[1], start, reach, target)
			_show(twin, part[0], at, part[1], start, reach, target)
			out.carried = maxf(out.carried, body._stance.body.z)
			for foot: String in FEET:
				var bone: int = body.skeleton.find_bone(foot)
				var off: Vector3 = body._bone_place(bone).origin - twin._bone_place(bone).origin
				if off.y > 0.002:
					slid[foot] = 0.0
				elif was.has(foot):
					slid[foot] = slid.get(foot, 0.0) + (off - was[foot]).slide(Vector3.UP).length()
					out.slid = maxf(out.slid, slid[foot])
				was[foot] = off
		start += part[1]
	body.free()
	twin.free()
	return out


## A lunge as long as its legs reach over, which for a longer one drag the feet.
func _feet_stay_in_a_lunge() -> String:
	var most := 0.0
	var least := INF
	for i in TIMES:
		var size := _rng.randf_range(0.6, 1.5)
		var longest := _rng.randf_range(0.3, LUNGE) * _leg(size)
		var reach := 0.5 + 0.15 + Creature.SHY + longest
		var course := [["idle", 8], ["windup", _rng.randi_range(24, 90)], ["strike", 6], ["recover", _rng.randi_range(24, 60)], ["idle", 20]]
		var target := Vector3(0.0, 0.0, reach - _rng.randf_range(0.0, 0.5) * longest)
		var steps := _slid({"size": size}, course, reach, target)
		var glides := _slid({"size": size, "steps": []}, course, reach, target)
		if not is_equal_approx(steps.carried, glides.carried) or steps.carried < 0.4 * longest:
			return "asked for %.3f m its body goes %.3f, and %.3f with its feet along" % [longest, steps.carried, glides.carried]
		most = maxf(most, steps.slid)
		least = minf(least, glides.slid / steps.carried)
	print("lunges of up to %.2f of its leg: a foot on the ground slides %.4f m at most; one that goes along slides %.2f of the way at least" % [LUNGE, most, least])
	if most > SKATE:
		return "a foot slides %.4f m" % most
	return "" if least > 1.0 else "a foot that goes along is not seen to slide"


## Signed distance [m at size 1] of a leg's knee off the line from hip to foot: positive ahead, negative back.
func _knee_side(body: Node3D, leg: Array, size: float) -> float:
	var on: Array = leg.map(func(bone: String) -> Vector3: return body._bone_place(body.skeleton.find_bone(bone)).origin)
	var span := maxf((on[0] as Vector3).distance_to(on[2]), 0.0001)
	return ((on[1] as Vector3) - (on[0] as Vector3)).cross((on[2] as Vector3) - (on[1] as Vector3)).x / (span * size)


## However far a foot goes from under the body, in whichever order the two step, no knee goes over to the
## other side of its leg, for a body whose knees bend ahead and for one whose knees bend back.
func _knees_keep_their_side() -> String:
	for sample: Array in [[LIKE, "ahead"], ["steppe_harpy", "back"]]:
		var kind: String = sample[0]
		var way: String = sample[1]
		var sign := 1.0 if way == "ahead" else -1.0
		var least := INF
		for i in TIMES:
			var size := _rng.randf_range(0.6, 1.5)
			var row: Dictionary = Bodies.row(kind).duplicate(true)
			row.merge({"size": size, "steps": [0, 1] if i % 2 == 0 else [1, 0], "horn": 0.5, "depth": 0.15}, true)
			row.weight.knees = way
			var body: Node3D = Creature.new(kind + "_lunge", 1, row)
			root.add_child(body)
			var leg_len := _leg_of(body, row.weight.legs[0])
			var longest := _rng.randf_range(0.3, LUNGE) * leg_len
			var reach := 0.5 + 0.15 + Creature.SHY + longest
			var target := Vector3(0.0, 0.0, reach - _rng.randf_range(0.0, 1.0) * longest)
			var start := 0
			for part: Array in [["idle", 8], ["windup", _rng.randi_range(24, 90)], ["strike", 6], ["recover", _rng.randi_range(24, 60)], ["idle", 20]]:
				for at: int in part[1]:
					_show(body, part[0], at, part[1], start, reach, target)
					for leg: Array in row.weight.legs:
						least = minf(least, sign * _knee_side(body, leg, size))
				start += part[1]
			body.free()
		print("%s (%s): knee is never less than %.4f m to its side" % [kind, way, least])
		if least <= -STRAIGHT:
			return "%s (%s): a knee goes %.3f m over to the other side" % [kind, way, -least]
	return ""


## Every body whose `weight` names legs has clips and standing hits that agree with its `knees` setting;
## flipping `knees` to the opposite side must be caught by the same check on every such body.
func _rows_agree_with_clips() -> String:
	var checked := 0
	var seen_ways := {}
	for kind: String in Bodies.ROWS:
		var row: Dictionary = Bodies.row(kind)
		if not row.weight.has("legs"):
			continue
		var way: String = row.weight.get("knees", "back")
		if not way in ["ahead", "back"]:
			return "%s: unknown weight.knees %s" % [kind, way]
		var failure := _check_row_knees(kind, row)
		if failure != "":
			return failure
		var flipped: Dictionary = row.duplicate(true)
		flipped.weight.knees = "back" if way == "ahead" else "ahead"
		if _check_row_knees(kind, flipped) == "":
			return "contradicting weight.knees on %s (%s -> %s) was not caught" % [kind, way, flipped.weight.knees]
		seen_ways[way] = kind
		checked += 1
	if not seen_ways.has("ahead") or not seen_ways.has("back"):
		return "expected both ahead and back bodies in creature_bodies.gd, saw %s" % [seen_ways.keys()]
	print("row knees match clips and standing hits: %d bodies checked (both sides verified + contradictions caught)" % checked)
	return ""


func _check_row_knees(kind: String, row: Dictionary) -> String:
	var way: String = row.weight.get("knees", "back")
	var sign := 1.0 if way == "ahead" else -1.0
	var size := float(row.get("size", 1.0))
	var body: Node3D = Creature.new(kind + "_knees_" + way, 1, row)
	root.add_child(body)
	var clips: Array[String] = []
	for key: String in ["idle", "move", "notice", "attack", "attack_left", "death"]:
		var clip: String = str(row.get(key, ""))
		if clip != "" and not clip in clips:
			clips.append(clip)
	if row.has("run") and row.run is Dictionary and str(row.run.get("clip", "")) != "":
		var run_clip: String = str(row.run.clip)
		if not run_clip in clips:
			clips.append(run_clip)
	var least := INF
	var most := -INF
	var worst := ""
	for clip: String in clips:
		var span: Vector2 = body._window(clip)
		for step in 17:
			body._seek(clip, span.x + span.y * float(step) / 16.0)
			for leg: Array in row.weight.legs:
				var side := sign * _knee_side(body, leg, size)
				if side < least:
					least = side
					worst = "%s step %d (%s)" % [clip, step, leg[1]]
				most = maxf(most, side)
	# Also blows from every side at any moment of standing (give_way over idle), where straight legs rely on weight.knees.
	var hurt_most := -INF
	for turn in 8:
		var toward := Vector3.FORWARD.rotated(Vector3.UP, turn * PI / 4.0)
		var since: float = _rng.randf() * body._window(str(row.idle)).y
		var sway := StruckSway.new()
		var blow := Blow.new()
		blow.toward = toward
		blow.motion = (toward + Vector3(0.2, -0.3, 0.0)).normalized()
		blow.at = Vector3(0.0, 0.55, 0.0) - toward * 0.2
		blow.force = 1.15
		sway.take(1, blow, 1.0)
		body.struck = sway
		var idle_row := {"phase": "idle", "heading": 0.0, "phase_start_tick": 0, "phase_end_tick": 0}
		sway.look(idle_row, 0.0, 64.0)
		body.present(Vector3.ZERO, idle_row, 0.0, 0.0, since)
		var hurt_row := {"phase": "hurt", "heading": 0.0, "phase_start_tick": 1, "phase_end_tick": 14}
		for at in range(1, 14):
			sway.look(hurt_row, float(at), 64.0)
			body.present(Vector3.ZERO, hurt_row, float(at) / 14.0, 14.0 * TICK, since + at * TICK, {"push": toward})
			for leg: Array in row.weight.legs:
				var side := sign * _knee_side(body, leg, size)
				if side < least:
					least = side
					worst = "hurt towards %d deg tick %d (%s)" % [turn * 45, at, leg[1]]
				most = maxf(most, side)
				hurt_most = maxf(hurt_most, side)
	body.free()
	if least <= -STRAIGHT:
		return "%s (%s): knee goes %.3f m to the wrong side at %s" % [kind, way, -least, worst]
	if most < 0.01 or hurt_most < 0.005:
		return "%s (%s): knees never bend to the %s side (clips %.4f, hurt %.4f)" % [kind, way, way, most, hurt_most]
	return ""


func _leg_of(body: Node3D, leg: Array) -> float:
	var hip: Vector3 = body._bone_place(body.skeleton.find_bone(leg[0])).origin
	var knee: Vector3 = body._bone_place(body.skeleton.find_bone(leg[1])).origin
	var foot: Vector3 = body._bone_place(body.skeleton.find_bone(leg[2])).origin
	return hip.distance_to(knee) + knee.distance_to(foot)


func _leg(size: float) -> float:
	var body := _body({"size": size})
	var out := _leg_of(body, ["leg_l", "shin_l", "foot_l"])
	body.free()
	return out


## A leg stretched out straight bends the way its row says as the body comes down.
func _knees_bend_as_told() -> String:
	for i in TIMES:
		for way: String in ["ahead", "back"]:
			var row: Dictionary = Bodies.row(LIKE).duplicate(true)
			row.weight.knees = way
			var body := _body({"weight": row.weight})
			body.present(Vector3.ZERO, {"phase": "idle", "heading": _rng.randf_range(-PI, PI)}, 0.0, 0.0, _rng.randf() * 3.0)
			for down: float in [-0.5, _rng.randf_range(0.02, 0.05)]:
				var by: Array[Vector3] = [Vector3.UP * down, Vector3.UP * down]
				body._weight.step(by)
			for leg: Array in row.weight.legs:
				var at: Array = leg.map(func(bone: String) -> Vector3: return body._bone_place(body.skeleton.find_bone(bone)).origin)
				var out: float = (at[1] - at[0]).slide((at[2] - at[0]).normalized()).z
				if (out > 0.0) != (way == "ahead") or absf(out) < 0.01:
					return "a knee told to bend %s goes %.3f m ahead" % [way, out]
			body.free()
	return ""


func _strikes_with_what_it_holds() -> String:
	for i in TIMES:
		var tip := Vector3(0.0, _rng.randf_range(0.2, 0.8), _rng.randf_range(-0.1, 0.1))
		var body := _body({"tip": tip, "horn": 0.0, "size": _rng.randf_range(0.5, 1.5)})
		var blow: Dictionary = body.own_blow()
		_show(body, "strike", 0, 6, 0, 0.0, Vector3.BACK)
		var at: Vector3 = body.skeleton.get_node("Attach_weapon/Thing").global_transform * tip
		body.free()
		if at.distance_to(blow.at) > 0.001 or blow.speed <= 0.0:
			return "its blow is told at %s and its sword is at %s" % [blow.at, at]
	return ""


func _falls_with_what_it_holds() -> String:
	var deepest := 0.0
	var loosest := 0.0
	for i in TIMES:
		var body := _body({"size": _rng.randf_range(0.8, 1.5)})
		_show(body, "idle", 0, 60, 0, 0.0, Vector3.BACK)
		var stood := _sword(body)
		var blow := Blow.new()
		blow.toward = Vector3.BACK.rotated(Vector3.UP, _rng.randf_range(-PI, PI))
		blow.motion = (blow.toward + Vector3.DOWN * _rng.randf()).normalized()
		blow.at = Vector3.UP * _rng.randf_range(body.struck_low, body.struck_high) - blow.toward * body.girth
		blow.force = _rng.randf_range(Blow.LEAST_FORCE, Blow.MOST_FORCE)
		var run: RefCounted = body.fall_by(blow, FallGround.new(Vector3.ZERO, func(_cell: Vector2i) -> Dictionary:
			return {"corners": Vector4.ZERO, "solid": false, "boxes": [] as Array[AABB]}), Vector3.ZERO, 0.0)
		var end := {}
		for step in 33:
			var seconds := step / 16.0
			body.present(Vector3.ZERO, {"phase": "fallen", "heading": 0.0, "phase_start_tick": 0}, seconds / 2.0, 2.0, seconds, {"fall": {"run": run, "seconds": seconds}})
			var now := _sword(body)
			if step == 0 and now.tip.distance_to(stood.tip) > 0.001:
				return "its sword jumps %.3f m as it is felled" % now.tip.distance_to(stood.tip)
			deepest = maxf(deepest, -now.low)
			loosest = maxf(loosest, now.grip.distance_to(body._bone_place(body.skeleton.find_bone("hand_r")).origin) / body._row.size)
			end = now
		run.stop()
		if end.tip.y > 0.5 * stood.tip.y:
			return "its sword stays %.2f m up" % end.tip.y
		body.present(Vector3.ZERO, {"phase": "idle", "heading": 0.0, "phase_start_tick": 640}, 0.0, 1.0, body._window(body._row.idle).y * 8.0, {})
		if _sword(body).tip.distance_to(stood.tip) > 0.001:
			return "its sword is not back in its hand"
		body.free()
	print("felled, its sword goes %.4f m into the ground at most and its grip %.3f m from its hand" % [deepest, loosest])
	if deepest > SUNK:
		return "its sword goes %.3f m into the ground" % deepest
	return "its sword is %.3f m from its hand" % loosest if loosest > TOUCH else ""


## Whatever the share of its wind-up that creeps, it comes to its hold as it rushes and to its blow
## as it strikes, and on the way it goes on at that share of an even pace at least.
func _creeps() -> String:
	for i in TIMES:
		var share := [0.0, 1.0][i] as float if i < 2 else _rng.randf()
		var body := _body({"creeps": share, "horn": 0.0})
		var hold: float = body._markers.telegraph_hold
		var ticks := _rng.randi_range(24, 200)
		var last := 0.0
		for at in ticks + 1:
			_show(body, "windup", at, ticks, 0, 0.0, Vector3.BACK)
			var now: float = body.observe().at
			var pace := now - last
			last = now
			if at > 0 and float(at) / ticks <= Creature.RUSH:
				var least := share * hold / Creature.RUSH / ticks
				if pace < least - 0.0001 or now > hold + 0.0001:
					return "with %.2f creeping it goes on by %.4f s of %.4f at %d of %d" % [share, pace, least, at, ticks]
				if share == 0.0 and float(at - 1) / ticks >= Creature.DRAW_END and pace > 0.0001:
					return "one that does not creep moves on at its hold"
		if absf(last - body._markers.contact) > 0.0001:
			return "it strikes at %.3f s of its clip and not %.3f" % [last, body._markers.contact]
		body.free()
	return ""
