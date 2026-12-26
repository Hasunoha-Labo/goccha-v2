extends "res://actor/tests/creature_joins_test.gd"
## How every creature body and the hero give way to a blow (struck_sway.gd), each beside a twin at
## the same thing that nothing struck: it goes with the blow, over feet that stand as far as they
## reach, near its place, and comes back; its own blow lands as the twin's; and whatever befalls it next, nothing jumps.

const CombatGear := preload("res://actor/combat_gear.gd")
const Figure := preload("res://actor/protagonist_figure.gd")
const RigPose := preload("res://actor/rig_pose.gd")
const StruckSway := preload("res://actor/struck_sway.gd")
const Blow := preload("res://actor/fall_blow.gd")
const FallGround := preload("res://actor/fall_ground.gd")
const HERO := "hero"
const TPS := 64.0
const HELD := 0.035 * TPS
const FELLED := 0.095 * TPS
const SIDES := 8
## A blow kicks a body that stands: a part may change its pace by the sway alone as suddenly as that
## and this much more, whatever the body is at; and more again as a windup stills it, which takes a
## fifth of that windup however short it is.
const MORE := 1.5
const STILLS := 2.3
## The feet of a body that is struck where it stands stay within this [m].
const SKATED := 0.015
## Six legs that reach no further come along with a body shoved the way they stretch, as far as this
## with the hardest blow [m].
const DRAGGED := 0.14
## No part of one that is felled goes further into the ground [m].
const FELLED_SUNK := 0.012
const LASTS_TICKS := 46
## How many lives a body is struck in for each phase the world can strike it in, and how much faster than the same
## blow moves one that stands it may move a part of it whatever comes next: what its own motion swings round
## meanwhile, as a long weapon, goes up to 2.4 times as fast.
const STRUCK_IN := 2
const FASTER := 3.0
## A blow has no part deeper in the ground than one that nothing struck has it, but for so much [m].
const DEEPER := 0.003
## Lives in which no leg walks: how one of them is cut into frames shows in nothing but the feet that step on the spot.
const STANDING := [
	[["idle", 9, 0], ["windup", 13, 0], ["hurt", 10, HELD], ["windup", 24, 0], ["idle", 20, 0]],
	[["idle", 9, 0], ["windup", 24, 0], ["strike", 6, 0], ["recover", 20, 0], ["idle", 20, 0]],
	[["still", 9, 0], ["open", 19, 0], ["idle", 20, 0]],
	[["still", 9, 0], ["hurt", 10, HELD], ["idle", 20, 0]],
]
const EXACT := 0.0002
## A body on many legs leans over them as they do [m].
const LEANT := 0.01
const CLOAK := ["cape_0", "cape_1"]
## What a body is at as it is struck, and once more later: [script, first tick a blow may land at,
## last, ticks to the next blow, or 0].
const TAKEN := [
	# As it stands, sets off, walks and stops, and once more in what the first left.
	[[["idle", 20, 0], ["move", 20, 0], ["idle", 12, 0], ["move", 40, 0]], 16, 56, 0],
	[[["idle", 90, 0]], 4, 5, 32],
	# In its windup, its strike and the opening after.
	[[["idle", 4, 0], ["windup", 48, 0], ["strike", 6, 0], ["recover", 44, 0], ["idle", 30, 0]], 0, 100, 0],
	[[["idle", 4, 0], ["windup", 24, 0], ["strike", 6, 0], ["recover", 32, 0], ["idle", 30, 0]], 0, 60, 32],
]
## Several may strike the hero at once, while the hero alone strikes creatures.
const TAKEN_BY_HERO := [[[["idle", 60, 0]], 4, 5, 1], [[["idle", 60, 0]], 4, 5, 6], [[["idle", 60, 0]], 4, 5, 13]]

## The hero's own weapons.
static var WIELDED: Array = Array(CombatGear.weapon_keys())

## A body whose lowest part is within the first of the ground stands on it, and one that is struck
## there does not leave it further than the other [m].
const HOVERS := 0.002
const HOVERED := 0.012

## By who is struck (_find_hardest), and by who gives way (_kick).
var _hardest := {}
## By kind, once known (_ends_of).
var _ends := {}
var _kicks := {}
## By who and what it does (_unstruck).
var _alone := {}


static func bodies() -> Array:
	return Bodies.ROWS.keys() + [HERO]


func _run() -> void:
	_find_hardest()
	Shares.run(self, _trial)


func _trial(kind: String) -> String:
	var failures := PackedStringArray()
	for check: Callable in [_goes_with_the_blow, _stays_out_of_the_ground, _lands_its_own_blow, _keeps_from_jumping, _falls_from_where_it_swung, _falls_clear_of_the_ground, _frames_do_not_matter, _goes_on_from_a_blow, _any_frames_show_the_same]:
		var failure: String = check.call(kind)
		if failure != "":
			failures.append("%s: %s" % [check.get_method(), failure])
	return "\n".join(failures)


func _body(kind: String) -> Node3D:
	if kind != HERO:
		return super(kind)
	var figure: Node3D = Figure.new()
	figure.auto_advance = false
	root.add_child(figure)
	figure.wear({"hand": "sword", "body": ""})
	return figure


## A blow that drives a body at the way `turn` round, down and across as a sword's does.
func _blow(turn: float, force: float) -> Blow:
	var blow := Blow.new()
	blow.toward = Vector3.BACK.rotated(Vector3.UP, turn)
	blow.motion = (blow.toward * 0.6 + blow.toward.cross(Vector3.UP) * 0.7 + Vector3.DOWN * 0.4).normalized()
	blow.at = Vector3.UP * 0.5 - blow.toward * 0.2
	blow.force = force
	return blow


func _pose(body: Node3D, row: Dictionary, tick: float, sway: StruckSway) -> void:
	if sway != null:
		sway.look({"phase": row.phase, "phase_start_tick": row.start, "phase_end_tick": row.start + row.ticks}, tick, TPS)
	body.struck = sway
	if body is Creature:
		_show(body, row, tick)
		return
	var held: float = row.held
	body.position = row.at
	if not body.present_combat({"phase": row.phase, "heading": row.heading}, clampf((tick - row.start - held) / (row.ticks - held), 0.0, 1.0), false):
		body.place(row.at, row.heading)
		body.advance(TICK)


func _bones(body: Node3D) -> Skeleton3D:
	return body.skeleton if body is Creature else body.skeleton()


## Where its bones are, and of each thing that hangs from one, such as the lid of a chest, the end furthest from it.
func _places(body: Node3D) -> PackedVector3Array:
	var out := PackedVector3Array()
	var bones := _bones(body)
	for bone in bones.get_bone_count():
		out.append(bones.global_transform * bones.get_bone_global_pose(bone).origin)
	if body is Creature:
		for end: Array in _ends_of(body):
			out.append(bones.global_transform * bones.get_bone_global_pose(end[0]) * (end[1] as Vector3))
	return out


## [bone, where in its frame] of what hangs from each.
func _ends_of(body: Node3D) -> Array:
	if not _ends.has(body.kind):
		_ends[body.kind] = _hooks(body).map(func(hook: BoneAttachment3D) -> Array:
			var end := Vector3.ZERO
			for mesh: MeshInstance3D in hook.find_children("*", "MeshInstance3D", true, false):
				for i in 8:
					var at := RigPose.transform_under(mesh, hook) * mesh.get_aabb().get_endpoint(i)
					end = at if at.length() > end.length() + 0.001 else end
			return [_bones(body).find_bone(hook.bone_name), end])
	return _ends[body.kind]


func _hooks(body: Node3D) -> Array[Node]:
	return _bones(body).find_children("*", "BoneAttachment3D", false, false) if body is Creature else ([] as Array[Node])


## What the place of that number belongs to.
func _place_name(body: Node3D, place: int) -> String:
	var bones := _bones(body)
	return bones.get_bone_name(place) if place < bones.get_bone_count() else "what hangs from " + str(_hooks(body)[place - bones.get_bone_count()].bone_name)


## Where the body itself is: the bone that carries it, or all of it.
func _middle(body: Node3D) -> Vector3:
	var carrier := "pelvis" if not body is Creature else str(body._row.weight.get("carrier", ""))
	if carrier == "":
		return body._model.global_position
	var bones := _bones(body)
	return bones.global_transform * bones.get_bone_global_pose(bones.find_bone(carrier)).origin


## Which way the first part that leans with a blow is tipped, level.
func _tipped(body: Node3D, twin: Node3D) -> Vector3:
	var row: Dictionary = body._row.struck if body is Creature else body.STRUCK
	var bone := _bones(body).find_bone(row.lean.keys()[0])
	var one := _bones(body).global_basis * _bones(body).get_bone_global_pose(bone).basis.orthonormalized()
	var other := _bones(twin).global_basis * _bones(twin).get_bone_global_pose(bone).basis.orthonormalized()
	var top := one * other.inverse() * Vector3.UP
	return Vector3(top.x, 0.0, top.z)


func _feet_of(body: Node3D) -> PackedStringArray:
	if not body is Creature:
		return ["foot_l", "foot_r"]
	return PackedStringArray(body._row.weight.get("legs", []).map(func(leg: Array) -> String: return leg[2]))


## The force of the hardest blow one of `kind` takes: of the hero's weapons, or of any creature's.
func _find_hardest() -> void:
	for striker: String in Bodies.ROWS.keys() + [HERO]:
		var body := _body(striker)
		for weapon: String in [""] + WIELDED if striker == HERO else [""]:
			if striker == HERO:
				body.wear({"hand": weapon, "body": ""})
			var force: float = Blow.landed(body.own_blow(), Transform3D.IDENTITY, Vector3.BACK, 0.2, 0.0, 1.0).force
			for kind: String in Bodies.ROWS.keys() if striker == HERO else [HERO]:
				_hardest[kind] = maxf(_hardest.get(kind, 0.0), force)
		body.free()


func _goes_with_the_blow(kind: String) -> String:
	var body := _body(kind)
	var twin := _body(kind)
	var points := Probe.corners(_bones(body))
	var ticks := _ticks(body, [["idle", 4, 0], ["hurt", 10, 0], ["idle", 60, 0]])
	var furthest := 0.0
	var skated := 0.0
	var dragged := [0.0, ""]
	var sunk := 0.0
	var least := INF
	var tick := 0
	for side in SIDES:
		for force: float in [Blow.LEAST_FORCE, _hardest[kind]]:
			var blow := _blow(side * TAU / SIDES, force)
			var sway := StruckSway.new()
			var most := 0.0
			var way := Vector3.ZERO
			var tipped := Vector3.ZERO
			for row in ticks:
				var at: int = tick % ticks.size()
				if at == 4:
					sway.take(tick, blow, 1.0)
					sway.stop(tick, HELD)
				var now := row.duplicate()
				now.start = row.start + tick - at
				_pose(body, now, tick, sway if at >= 4 else null)
				_pose(twin, now, tick, null)
				tick += 1
				var one := _places(body)
				var other := _places(twin)
				var apart := 0.0
				for bone in one.size():
					apart = maxf(apart, one[bone].distance_to(other[bone]))
				# The cloak gives way at once.
				if at in [4, 5] and apart > (0.02 if kind == HERO else 0.0001):
					return "it has given way %.4f m as the blow lands" % apart
				if at >= 4 + LASTS_TICKS and apart > 0.0001:
					return "it is still %.4f m off when the swing is over" % apart
				most = maxf(most, apart)
				var off := _middle(body) - _middle(twin)
				if off.length() > way.length():
					way = off
					tipped = _tipped(body, twin)
				furthest = maxf(furthest, Vector2(off.x, off.z).length())
				if body is Creature and body._legs != null:
					var stand: Array = body._legs.feet()
					var stood: Array = twin._legs.feet()
					for foot in stand.size():
						if stand[foot].distance_to(stood[foot]) > dragged[0]:
							dragged = [stand[foot].distance_to(stood[foot]), "foot %d, side %d, force %.2f, tick %d" % [foot, side, force, at - 4]]
				for foot in _feet_of(body):
					var bone := _bones(body).find_bone(foot)
					skated = maxf(skated, one[bone].distance_to(other[bone]))
				if at % 4 == 0:
					sunk = _depth(body, points, sunk)[0]
			least = minf(least, most)
			way.y = 0.0
			if way.normalized().dot(blow.toward) < 0.7 or tipped.normalized().dot(blow.toward) < 0.4:
				return "struck from side %d it goes %s and tips %s for a blow toward %s" % [side, way.normalized(), tipped, blow.toward]
	body.free()
	twin.free()
	print("%s: a part goes %.3f m or more with a blow, the body %.3f m at most; its feet %.4f m; %.3f m in the ground" % [kind, least, furthest, skated, sunk])
	if dragged[0] > 0.0:
		print("%s: a blow drags a foot of its many %.3f m: %s" % [kind, dragged[0], dragged[1]])
	if least < 0.05:
		return "a blow moves it only %.3f m" % least
	if furthest > OFF or skated > SKATED or dragged[0] > DRAGGED or sunk > SUNK:
		return "drawn %.3f m off its place, a foot %.4f m, one of many %.3f m, %.3f m in the ground" % [furthest, skated, dragged[0], sunk]
	return ""


## Struck from any side at any moment of a blow of its own, on its feet and walking, no part of it,
## nor what the hero holds, goes further into the ground than any motion may, or than it does unstruck;
## nor does one that stands on it leave it.
func _stays_out_of_the_ground(kind: String) -> String:
	var deepest := [0.0, ""]
	var highest := [0.0, ""]
	for weapon: String in WIELDED if kind == HERO else [""]:
		# One for each side it is struck from, all beside the same twin.
		var bodies: Array[Node3D] = []
		for side in SIDES:
			bodies.append(_body(kind))
		var twin := _body(kind)
		if kind == HERO:
			for one: Node3D in bodies + [twin]:
				one.wear({"hand": weapon, "body": ""})
		var points := Probe.corners(_bones(twin))
		var own: Array = EnemyRecord.wielded(weapon) if kind == HERO else blows.back()
		var fought := [["idle", 4, 0], ["windup", own[0], 0], ["strike", own[1], 0]]
		var opened: int = 4 + own[0] + own[1]
		var struck := []
		for at: int in [4, 4 + own[0] / 2, opened - 5, opened - 2]:
			struck.append([fought + [["recover", own[2], 0], ["idle", 30, 0]], at])
		for at: int in [1, 6, own[2] - 4]:
			struck.append([fought + [["recover", at, 0], ["hurt", 10, HELD], ["recover", own[2] - at, 0], ["idle", 20, 0]], opened + at])
		struck.append([[["move", 20, 0], ["hurt", 10, HELD], ["move", 30, 0]], 20])
		for script: Array in struck:
			var ticks := _ticks(twin, script[0])
			var taken: int = script[1]
			var sways: Array[StruckSway] = []
			for side in SIDES:
				sways.append(StruckSway.new())
				sways[side].take(taken, _blow(side * TAU / SIDES + ticks[taken].heading, _hardest[kind]), 1.0)
				sways[side].stop(taken, HELD)
			for tick in range(0 if script[0][0][0] == "move" else taken, mini(taken + LASTS_TICKS, ticks.size())):
				_pose(twin, ticks[tick], tick, null)
				var looks := tick >= taken and (tick - taken) % 2 == 1
				var stood: float = _depth(twin, points, -INF)[0] if looks else 0.0
				for side in SIDES:
					_pose(bodies[side], ticks[tick], tick, sways[side] if tick >= taken else null)
					if not looks:
						continue
					var deep := _depth(bodies[side], points, -INF)
					var when := "%s of %s, side %d, struck at %d of %s, %d ticks later" % [deep[1], weapon, side, taken, script[0], tick - taken]
					if deep[0] > deepest[0] and deep[0] > stood + 0.001:
						deepest = [deep[0], when]
					if stood > -HOVERS and -deep[0] > highest[0]:
						highest = [-deep[0], when]
		for body in bodies:
			body.free()
		twin.free()
	print("%s: struck in whatever it is at, it goes %.4f m into the ground: %s" % [kind, deepest[0], deepest[1]])
	print("%s: and %.4f m off it: %s" % [kind, highest[0], highest[1]])
	if highest[0] > HOVERED:
		return "%.4f m off the ground: %s" % highest
	return "%.4f m into the ground: %s" % deepest if deepest[0] > SUNK else ""


## How deep the deepest part is, and which, if it is deeper than `known`: what the hero holds too.
func _depth(body: Node3D, corners: Array[Dictionary], known: float) -> Array:
	var deepest := Probe.depth(_bones(body), corners, known)
	var held: MeshInstance3D = null if body is Creature else body._gear.weapon()
	if held != null:
		var box := held.mesh.get_aabb()
		for i in 8:
			var deep := -(held.global_transform * box.get_endpoint(i)).y
			if deep > deepest[0]:
				deepest = [deep, "weapon"]
	return deepest


## Struck at any moment of its windup or before, it strikes as one that was not: from the last of
## the windup until its recovery is over. Struck in the tick its blow lands, that blow is met as is,
## but for the cloak, which gives way at once.
func _lands_its_own_blow(kind: String) -> String:
	for blow: Array in blows:
		var before := 8
		var script := [["idle", before, 0], ["windup", blow[0], 0], ["strike", blow[1], 0], ["recover", blow[2], 0]]
		var twin: Array[PackedVector3Array] = _unstruck(kind, script).places
		for struck in range(0, before + blow[0] + 1, 3):
			var body := _body(kind)
			var ticks := _ticks(body, script)
			var lands: int = before + blow[0]
			var sway := StruckSway.new()
			var swung := 0.0
			for tick in ticks.size():
				if tick == struck:
					sway.take(tick, _blow(1.0, _hardest[kind]), 1.0)
					sway.stop(tick, HELD)
				_pose(body, ticks[tick], tick, sway if tick >= struck else null)
				var apart := _furthest_apart(body, twin[tick], CLOAK if tick == struck else [])
				swung = maxf(swung, apart)
				if (tick == lands or (struck < lands and tick >= lands - 0.04 * blow[0])) and apart > 0.0001:
					return "struck at tick %d of a windup of %d, it is %.4f m off at tick %d" % [struck - before, blow[0], apart, tick - before]
			body.free()
			if swung < 0.02 and struck < lands - 12:
				return "struck at tick %d of a windup of %d, it did not give way" % [struck - before, blow[0]]
	return ""


func _furthest_apart(body: Node3D, other: PackedVector3Array, but_for: Array = []) -> float:
	var one := _places(body)
	var most := 0.0
	for bone in one.size():
		if _place_name(body, bone) in but_for:
			continue
		most = maxf(most, one[bone].distance_to(other[bone]))
	return most


## How suddenly the hardest blow has a body that stands give way, from any side [m a tick].
func _kick(kind: String) -> float:
	if not _kicks.has(kind):
		_kicks[kind] = range(0, 9).map(func(tick: int) -> float: return _swung(kind, [["idle", 60, 0]], [tick], -1).jerk[false]).max()
	return _kicks[kind]


func _keeps_from_jumping(kind: String) -> String:
	var kick := _kick(kind)
	var most := {true: [0.0, ""], false: [0.0, ""]}
	var furthest := 0.0
	for taken: Array in TAKEN + (TAKEN_BY_HERO if kind == HERO else []):
		for first in range(taken[1], taken[2], 5):
			var seen := _swung(kind, taken[0], [first] + ([first + taken[3]] if taken[3] > 0 else []), -1)
			furthest = maxf(furthest, seen.off)
			for stilled: bool in most:
				var jerk: float = seen.jerk[stilled] / (2.0 if taken[3] == 1 else 1.0)
				if jerk > most[stilled][0]:
					most[stilled] = [jerk, "%s, struck at %d, tick %d (%s)" % [taken, first, seen.when[stilled], seen.part[stilled]]]
	print("%s: a blow kicks a part by %.3f m a tick, at most by %.3f in whatever it is at and %.3f in a windup; %.3f m off its place" % [
		kind, kick, most[false][0], most[true][0], furthest])
	if most[false][0] > kick * MORE:
		return "a part jumps by %.3f m: %s" % most[false]
	if most[true][0] > kick * STILLS:
		return "a part jumps by %.3f m in a windup: %s" % most[true]
	return "drawn %.3f m off its place" % furthest if furthest > OFF else ""


## Felled in the middle of a swing, it goes on from there. How a limp body does is fall_test.gd's.
func _falls_from_where_it_swung(kind: String) -> String:
	var body := _body(kind)
	var limp: bool = not body is Creature or body.falls_limp()
	body.free()
	if limp:
		return _falls_limp_from_where_it_swung(kind)
	var most := [0.0, 0]
	for felled in range(5, 40, 4):
		var seen := _swung(kind, [["idle", 4 + felled, 0], ["fallen", 40, FELLED]], [4], 4 + felled)
		if seen.jerk[false] > most[0]:
			most = [seen.jerk[false], felled]
	print("%s: felled in a swing, a part changes pace by %.3f m a tick at most, %d ticks into it" % [kind, most[0], most[1]])
	return "a part jumps by %.3f m, felled %d ticks into a swing" % most if most[0] > _kick(kind) * MORE else ""


## A body the solver fells is, in the first moment of its fall, as it was last shown.
func _falls_limp_from_where_it_swung(kind: String) -> String:
	for felled in range(3, 40, 6):
		var body := _body(kind)
		var ticks := _ticks(body, [["idle", 4, 0], ["hurt", 10, 0], ["idle", 40, 0]])
		var sway := StruckSway.new()
		for tick in 4 + felled:
			if tick == 4:
				sway.take(tick, _blow(1.0, _hardest[kind]), 1.0)
				sway.stop(tick, HELD)
			_pose(body, ticks[tick], tick, sway)
		var shown := _places(body)
		var ground := FallGround.new(body.position, func(_cell: Vector2i) -> Dictionary:
			return {"corners": Vector4.ZERO, "solid": false, "boxes": [] as Array[AABB]})
		var blow := _blow(1.0, _hardest[kind])
		var row := {"phase": "fallen", "heading": 0.0, "phase_start_tick": 4 + felled}
		if body is Creature:
			var run: RefCounted = body.fall_by(blow, ground, body.position, 0.0)
			body.present(body.position, row, 0.0, 1.0, (4 + felled) * TICK, {"fall": {"run": run, "seconds": 0.0}})
		else:
			var run: RefCounted = body.fall_by(blow, ground, 0.0)
			body.present_combat(row, 0.0, false, {"run": run, "seconds": 0.0})
		var now := _places(body)
		body.free()
		for bone in now.size():
			if now[bone].distance_to(shown[bone]) > 0.001:
				return "felled %d ticks into a swing, bone %d jumps %.4f m" % [felled, bone, now[bone].distance_to(shown[bone])]
	return ""


## Felled as it sets off, walks or swings, no part of it goes further into the ground than any
## motion may.
func _falls_clear_of_the_ground(kind: String) -> String:
	var body := _body(kind)
	var limp: bool = not body is Creature or body.falls_limp()
	var corners := Probe.corners(_bones(body))
	body.free()
	if limp:
		return ""
	var deepest := [0.0, ""]
	for walked: int in [12, 30]:
		for felled: int in [1, 3, 7]:
			for swings: bool in [false, true]:
				body = _body(kind)
				var ticks := _ticks(body, [["move", walked, 0], ["hurt", felled, HELD], ["fallen", 22, FELLED]])
				var sway := StruckSway.new()
				sway.take(walked, _blow(2.5, _hardest[kind]), 1.0)
				sway.stop(walked, HELD)
				for tick in ticks.size():
					if tick == walked + felled:
						sway.stop(tick, FELLED)
					_pose(body, ticks[tick], tick, sway if swings and tick >= walked else null)
					if tick > walked + felled and tick % 2 == 0:
						var deep: float = _depth(body, corners, deepest[0])[0]
						if deep > deepest[0]:
							deepest = [deep, "walked %d, felled after %d, swings %s, tick %d" % [walked, felled, swings, tick - walked - felled]]
				body.free()
	print("%s: felled, it goes %.4f m into the ground: %s" % [kind, deepest[0], deepest[1]])
	return "%.4f m into the ground: %s" % deepest if deepest[0] > FELLED_SUNK else ""


## What the sway alone does to a body: how suddenly a part changes its pace by it, when, which, and
## how far off its place the body is drawn. Each of `blows` is taken at its tick.
func _swung(kind: String, script: Array, blows: Array, felled: int) -> Dictionary:
	var body := _body(kind)
	var alone := _unstruck(kind, script)
	var sway := StruckSway.new()
	var last := PackedVector3Array()
	var pace := PackedVector3Array()
	var seen := {"jerk": {true: 0.0, false: 0.0}, "when": {}, "part": {}, "off": 0.0}
	var ticks := _ticks(body, script)
	for tick in ticks.size():
		if tick in blows:
			sway.take(tick, _blow(tick * 0.7, _hardest[kind]), 1.0)
			sway.stop(tick, HELD)
		if tick == felled:
			sway.stop(tick, FELLED)
		_pose(body, ticks[tick], tick, sway)
		var one := _places(body)
		var other: PackedVector3Array = alone.places[tick]
		var by := PackedVector3Array()
		var gone := PackedVector3Array()
		var stilled: bool = ticks[tick].phase == "windup" and tick >= ticks[tick].start + 0.7 * ticks[tick].ticks
		for bone in one.size():
			by.append(one[bone] - other[bone])
			if not last.is_empty():
				gone.append(by[bone] - last[bone])
			if not pace.is_empty() and gone[bone].distance_to(pace[bone]) > seen.jerk[stilled]:
				seen.jerk[stilled] = gone[bone].distance_to(pace[bone])
				seen.when[stilled] = tick
				seen.part[stilled] = _place_name(body, bone)
		last = by
		pace = gone
		if not alone.plain.is_empty():
			var off: Vector3 = _middle(body) - alone.plain[tick]
			seen.off = maxf(seen.off, Vector2(off.x, off.z).length())
	body.free()
	return seen


## A twin at `script` that nothing strikes, tick by tick: where its parts are, and where it is that walks, only where
## its joins have it, without its weight going to and fro. It does the same beside every blow, so it does it once.
func _unstruck(kind: String, script: Array) -> Dictionary:
	var key := [kind, script]
	if _alone.has(key):
		return _alone[key]
	var twin := _body(kind)
	var plain := _body(kind) if twin is Creature and script.any(func(part: Array) -> bool: return part[0] == "move") else null
	if plain != null:
		plain._weight._row = {"shift": 0.0, "sink": 0.0, "lean": {}}
	var places: Array[PackedVector3Array] = []
	var middles := PackedVector3Array()
	var ticks := _ticks(twin, script)
	for tick in ticks.size():
		_pose(twin, ticks[tick], tick, null)
		places.append(_places(twin))
		if plain != null:
			_pose(plain, ticks[tick], tick, null)
			middles.append(_middle(plain) - plain._model.global_position + plain.global_position)
	if plain != null:
		plain.free()
	twin.free()
	_alone[key] = {"places": places, "plain": middles}
	return _alone[key]


## One frame a tick or four, and a second look at the same moment.
func _frames_do_not_matter(kind: String) -> String:
	if kind == HERO:
		return ""
	for script: Array in [[["idle", 8, 0], ["move", 12, 0], ["hurt", 10, HELD], ["hurt", 10, HELD], ["move", 12, 0]],
			[["windup", 24, 0], ["strike", 6, 0], ["recover", 12, 0], ["hurt", 10, HELD], ["recover", 12, 0], ["idle", 20, 0]],
			[["idle", 8, 0], ["hurt", 10, HELD], ["fallen", 30, FELLED]]]:
		var bodies: Array[Node3D] = [_body(kind), _body(kind)]
		if script[-1][0] == "fallen" and bodies[0].falls_limp():
			continue
		var sways := [StruckSway.new(), StruckSway.new()]
		var ticks := _ticks(bodies[0], script)
		for tick in ticks.size():
			var row := ticks[tick]
			if tick > 0:
				for quarter in 3:
					_pose(bodies[1], ticks[tick - 1], tick - 0.75 + 0.25 * quarter, sways[1])
			if tick == row.start and row.phase in ["hurt", "fallen"]:
				for sway: StruckSway in sways:
					if row.phase == "hurt":
						sway.take(tick, _blow(1.0, _hardest[kind]), 1.0)
					sway.stop(tick, row.held)
			_pose(bodies[0], row, tick, sways[0])
			_pose(bodies[1], row, tick, sways[1])
			_pose(bodies[1], row, tick, sways[1])
			var apart := _furthest_apart(bodies[0], _places(bodies[1]))
			if apart > SAME:
				return "tick %d of %s is %.4f m elsewhere when slowed" % [tick, script, apart]
		for body in bodies:
			body.free()
	return ""


## Struck at any moment of any phase and seen at any frame rate, no part jumps as the hurt ends, whatever comes next,
## or goes into the ground: the blow moves it only as fast as one that stands (still and open have folded limbs).
func _goes_on_from_a_blow(kind: String) -> String:
	if kind == HERO:
		return ""
	var chance := RandomNumberGenerator.new()
	chance.seed = 423
	var told := Bodies.row(kind)
	var stands := 0.0
	for side in range(0, SIDES, 2):
		stands = maxf(stands, _struck_life(kind, "idle", 12, "idle", 240.0, 0.0, side * TAU / SIDES).pace)
	var most := {"pace": 0.0, "when": "", "sunk": 0.0, "deep": ""}
	for was: String in ["idle", "move", "windup", "strike", "recover", "hurt", "notice", "still", "open"]:
		if was in ["notice", "still", "open"] and not told.has(was):
			continue
		var nexts := ["idle", "move", "windup"] + (["notice"] if told.has("notice") else []) + (["recover"] if was in ["strike", "recover"] else [])
		for each in STRUCK_IN:
			var next: String = nexts[chance.randi() % nexts.size()]
			var seen := _struck_life(kind, was, chance.randi_range(1, 40), next, chance.randf_range(20.0, 240.0), chance.randf(), chance.randf_range(0.0, TAU))
			if seen.pace > most.pace:
				most.pace = seen.pace
				most.when = seen.when
			if seen.sunk > most.sunk:
				most.sunk = seen.sunk
				most.deep = seen.deep
	print("%s: a blow moves a part by %.1f m/s where it stands and by %.1f at most: %s; %.4f m into the ground: %s" % [
		kind, stands, most.pace, most.when, most.sunk, most.deep])
	if most.pace > stands * FASTER:
		return "a blow moves a part by %.1f m/s, %.1f where it stands: %s" % [most.pace, stands, most.when]
	return "%.4f m into the ground: %s" % [most.sunk, most.deep] if most.sunk > SUNK else ""


## One of `kind` struck from `side`, `cut` ticks into `was`, that goes on with `next` after the hurt, beside a twin that
## has the same life but for the blow: how fast the blow alone moves a part at most [m/s], and how deep into the ground.
func _struck_life(kind: String, was: String, cut: int, next: String, fps: float, shifted: float, side: float) -> Dictionary:
	var body := _body(kind)
	var twin := _body(kind)
	var points := Probe.corners(_bones(body))
	var whole: int = {"windup": 48, "strike": 6, "recover": 44, "hurt": 10}.get(was, 0)
	if was in ["notice", "open"]:
		whole = roundi(body._window(body._row[was]).y * TPS)
	if whole > 0:
		cut = mini(cut, whole)
	var before: Array = {"strike": [["idle", 4, 0], ["windup", 48, 0]], "recover": [["idle", 4, 0], ["windup", 48, 0], ["strike", 6, 0]],
			"open": [["still", 6, 0]], "still": []}.get(was, [["idle", 8, 0]])
	var ticks := _ticks(body, before + [[was, cut, 0], ["hurt", 10, HELD], [next, 48, 0]])
	var hit := ticks.size() - 58
	for row in ticks:
		if whole > 0 and row.start == hit - cut:
			row.ticks = whole
			row.span = whole * TICK
	var sway := StruckSway.new()
	sway.take(hit, _blow(side, _hardest[kind]), 1.0)
	sway.stop(hit, HELD)
	var out := {"pace": 0.0, "when": "", "sunk": 0.0, "deep": ""}
	var last := PackedVector3Array()
	var step := TPS / fps
	var tick := shifted * step
	while tick < hit + 24:
		var row := _at(ticks, tick)
		_pose(twin, row, tick, null)
		_pose(body, row, tick, sway if tick >= hit else null)
		var when := "after %d ticks of %s, then %s, at %.0f Hz, %.1f ticks after the blow" % [cut, was, next, fps, tick - hit]
		var one := _places(body)
		var other := _places(twin)
		for place in one.size():
			one[place] -= other[place]
			if not last.is_empty() and one[place].distance_to(last[place]) / (step * TICK) > out.pace:
				out.pace = one[place].distance_to(last[place]) / (step * TICK)
				out.when = "%s %s" % [_place_name(body, place), when]
		last = one
		if tick >= hit:
			var deep := _depth(body, points, out.sunk)
			if deep[0] > out.sunk and deep[0] > _depth(twin, points, -INF)[0] + DEEPER:
				out.sunk = deep[0]
				out.deep = "%s %s" % [deep[1], when]
		tick += step
	body.free()
	twin.free()
	return out


## What the world has at a moment between two ticks.
func _at(ticks: Array[Dictionary], tick: float) -> Dictionary:
	var row: Dictionary = ticks[floori(tick)].duplicate()
	row.at = (row.at as Vector3).lerp(ticks[floori(tick) + 1].at, tick - floorf(tick))
	return row


## A life cut into frames that begin at no tick is, at the same moments, as one cut into others: each phase begins
## when the world began it, not with the first frame that shows it.
func _any_frames_show_the_same(kind: String) -> String:
	if kind == HERO:
		return ""
	var chance := RandomNumberGenerator.new()
	chance.seed = 423
	for script: Array in STANDING:
		if script.any(func(part: Array) -> bool: return part[0] in ["still", "open"] and not Bodies.row(kind).has(part[0])):
			continue
		var slow := chance.randf_range(20.0, 60.0)
		var quick := chance.randf_range(100.0, 240.0)
		var one := _seen_at(kind, script, slow, chance.randf())
		var other := _seen_at(kind, script, quick, chance.randf())
		for look in one.size():
			for place: String in one[look]:
				var apart: float = (one[look][place] as Vector3).distance_to(other[look][place])
				if apart > (LEANT if Bodies.row(kind).get("gait", false) else EXACT):
					return "%s is %.4f m elsewhere at %.0f Hz than at %.0f, %.1f ticks into %s" % [place, apart, slow, quick, look * 2 + 1.5, script]
	return ""


## Where the parts of a body are at every other tick of `script`, seen at `fps` too, but for legs that step by themselves.
func _seen_at(kind: String, script: Array, fps: float, shifted: float) -> Array[Dictionary]:
	var body := _body(kind)
	var steps: PackedInt32Array = Body.limbs(body) if body._row.get("gait", false) else PackedInt32Array()
	var ticks := _ticks(body, script)
	var sway := StruckSway.new()
	for row in ticks:
		if row.phase == "hurt":
			sway.take(row.start, _blow(0.9, _hardest[kind]), 1.0)
			sway.stop(row.start, HELD)
			break
	var out: Array[Dictionary] = []
	var frame := shifted * TPS / fps
	var look := 1.5
	while look < ticks.size() - 1:
		var tick := minf(frame, look)
		_pose(body, _at(ticks, tick), tick, sway)
		if tick == look:
			var places := _places(body)
			out.append({})
			for bone in _bones(body).get_bone_count():
				if not bone in steps:
					out[-1][_place_name(body, bone)] = places[bone]
			look += 2.0
		else:
			frame += TPS / fps
	body.free()
	return out
