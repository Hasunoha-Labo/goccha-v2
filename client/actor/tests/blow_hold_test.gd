extends SceneTree
## A blow keeps the hold it began with (protagonist_figure.gd _shown_look). The bag takes no notice of a blow, so
## what is in the hand may be another thing, or none, at any moment of one. Every thing there is, whole and broken,
## in every move it has, is changed for every other in each phase: the body goes on just as one that keeps its
## thing, shows that to the end of the blow, and has the other in its hand as soon as that is over or the next
## begins. Its own blow lands as it was raised, too. Another of the same kind, and one that breaks, is seen at once.
## One that falls has what it has by then. A blow met in the middle, as after a load, has what is worn then.

const Beat := preload("res://actor/attack_beat.gd")
const Blow := preload("res://actor/fall_blow.gd")
const CombatGear := preload("res://actor/combat_gear.gd")
const FallGround := preload("res://actor/fall_ground.gd")
const Figure := preload("res://actor/protagonist_figure.gd")

## [phase, progress] a blow is looked at in, and which of them is the first after a change.
const MOMENTS := [["windup", 0.0], ["windup", 0.5], ["windup", 0.9], ["strike", 0.3], ["recover", 0.1], ["recover", 0.8]]
const CHANGES: Array[int] = [1, 3, 5]
const TICKS := {"windup": 100, "strike": 116, "recover": 122}
## The same place, and what a haft that is shorter, whole or broken, moves the hands by at most [m].
const SAME := 0.0001
const SHORTER := 0.002

var _failures := PackedStringArray()
var _blows := 0


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	var figure: Node3D = Figure.new()
	figure.auto_advance = false
	root.add_child(figure)
	var held := _held()
	var moves := {}
	for look in held:
		_is_met_in_the_middle(figure, look)
		for move in _moves(figure, look):
			moves[move] = true
			_goes_on(figure, look, move, held)
	_falls(figure, held)
	if moves.size() != Beat.ONE_HANDED.merged(Beat.BOTH_HANDED).size():
		_failures.append("only %s were struck" % [moves.keys()])
	print("%d blows, %d things, moves %s" % [_blows, held.size(), moves.keys()])
	if not _failures.is_empty():
		push_error("%d failures:\n%s" % [_failures.size(), "\n".join(_failures.slice(0, 20))])
		quit(1)
		return
	print("GOCCHA_TEST_OK")
	quit()


static func _held() -> Array[Dictionary]:
	var out: Array[Dictionary] = [{"hand": "", "body": ""}]
	for key in CombatGear.weapon_keys():
		out.append({"hand": key, "body": ""})
		out.append({"hand": key, "body": "", "hand_broken": true})
	return out


func _moves(figure: Node3D, look: Dictionary) -> Array:
	figure.wear(look)
	figure.present_combat({"phase": "idle"}, 0.0, true)
	return Beat.moves(figure._gear.parts, figure._gear.is_in_both_hands())


func _goes_on(figure: Node3D, look: Dictionary, move: String, held: Array[Dictionary]) -> void:
	var kept := _strike(figure, look, move, look, 0)
	for other in held:
		if other == look:
			continue
		var alike: bool = other.hand == look.hand
		for at in CHANGES:
			_blows += 1
			var what := "%s, %s for %s from %s on" % [move, look, other, MOMENTS[at]]
			var shown := _strike(figure, look, move, other, at)
			for i in range(at, MOMENTS.size()):
				var hand: Dictionary = shown[i].hand
				if hand.key != look.hand or hand.broken != (other if alike else look).has("hand_broken"):
					_failures.append("%s: has %s in the hand at %s" % [what, hand, MOMENTS[i]])
				var off := _apart(shown[i].bones, kept[i].bones)
				if off > (SHORTER if alike else SAME):
					_failures.append("%s: goes %.2f mm another way at %s" % [what, off * 1000.0, MOMENTS[i]])
				if not alike and shown[i].get("lands") != kept[i].get("lands"):
					_failures.append("%s: lands %s instead of %s" % [what, shown[i].lands, kept[i].lands])
			# It ends, or goes over into the next.
			var next := {"phase": "windup", "phase_start_tick": 200} if at == CHANGES[0] else {"phase": "idle"}
			figure.present_combat(next, 0.0, false, {}, 1.0 / 60.0)
			if _hand(figure).key != other.hand or _hand(figure).broken != other.has("hand_broken"):
				_failures.append("%s: still has %s in the hand after it" % [what, _hand(figure)])


## A fall takes long to begin, and asks only for what is worn: each thing is once let go for one of another kind, and
## once taken.
func _falls(figure: Node3D, held: Array[Dictionary]) -> void:
	for i in held.size():
		var look := held[i]
		var other := held[(i + 3) % held.size()]
		var moves := _moves(figure, look)
		_strike(figure, look, moves[i % moves.size()], other, CHANGES[1])
		figure.fall_by(Blow.unseen(0.0, 0.2, 0.9), FallGround.new(Vector3.ZERO, _open), 0.0)
		figure.own_blow()
		if _hand(figure) != {"key": other.hand, "broken": other.has("hand_broken")}:
			_failures.append("%s, changed for %s in its blow, falls with %s" % [look, other, _hand(figure)])


func _is_met_in_the_middle(figure: Node3D, look: Dictionary) -> void:
	for i in MOMENTS.size():
		# What the last blow was dealt with is no matter to it.
		figure.wear({"hand": "" if look.hand != "" else "halberd", "body": ""})
		figure.present_combat({"phase": "strike", "phase_start_tick": 50}, 0.5, true)
		figure.wear(look)
		for j in range(i, MOMENTS.size()):
			var phase: String = MOMENTS[j][0]
			figure.present_combat({"phase": phase, "phase_start_tick": TICKS[phase]}, MOMENTS[j][1], j == i)
			if _hand(figure) != {"key": look.hand, "broken": look.has("hand_broken")} or not figure._blow.move in Beat.moves(figure._gear.parts, figure._gear.is_in_both_hands()):
				_failures.append("%s, met at %s: %s strikes %s at %s" % [look, MOMENTS[i], _hand(figure), figure._blow.move, MOMENTS[j]])


## Has `move` struck with `look`, and `other` worn from the moment `at` on. What is seen at each.
func _strike(figure: Node3D, look: Dictionary, move: String, other: Dictionary, at: int) -> Array[Dictionary]:
	var among := _moves(figure, look)
	figure._last_move = among[posmod(among.find(move) - 1, among.size())]
	var out: Array[Dictionary] = []
	for i in MOMENTS.size():
		if i == at:
			figure.wear(other)
		var phase: String = MOMENTS[i][0]
		figure.present_combat({"phase": phase, "phase_start_tick": TICKS[phase]}, MOMENTS[i][1], false, {}, 1.0 / 60.0)
		var seen := {"hand": _hand(figure), "bones": _bones(figure)}
		if phase == "strike":
			# What the world has in the hand as the blow lands: a broken thing counts for nothing.
			var worn := other if i >= at else look
			seen.lands = figure.own_blow(figure.dealt_with("" if worn.has("hand_broken") else worn.hand))
			seen.hand = _hand(figure)
		out.append(seen)
	if figure._last_move != move:
		_failures.append("%s struck %s instead of %s" % [look, figure._last_move, move])
	return out


static func _open(_cell: Vector2i) -> Dictionary:
	return {"corners": Vector4.ZERO, "solid": false, "boxes": [] as Array[AABB]}


static func _hand(figure: Node3D) -> Dictionary:
	return {"key": figure.worn().hand, "broken": figure._gear._weapon_broken}


static func _bones(figure: Node3D) -> PackedVector3Array:
	var sk: Skeleton3D = figure.skeleton()
	var out := PackedVector3Array()
	for i in sk.get_bone_count():
		var pose := sk.get_bone_global_pose(i)
		out.append_array([pose.origin, pose * Vector3(0.1, 0.0, 0.0), pose * Vector3(0.0, 0.1, 0.0)])
	return out


static func _apart(one: PackedVector3Array, other: PackedVector3Array) -> float:
	var out := 0.0
	for i in one.size():
		out = maxf(out, one[i].distance_to(other[i]))
	return out
