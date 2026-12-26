extends SceneTree
## What has haft enough is held in both hands (combat_gear.gd), by the hero and by anybody on the
## same rig: standing, walking, turning, through the blow and out of it again the left hand stays
## closed about the haft, whatever is worn. A weapon without that haft leaves the left hand free.

const CharacterParts := preload("res://actor/character_parts.gd")
const CombatGear := preload("res://actor/combat_gear.gd")
const Blow := preload("res://actor/fall_blow.gd")
const Figure := preload("res://actor/protagonist_figure.gd")
const Bodies := preload("res://actor/creature_bodies.gd")
const Creature := preload("res://actor/creature_figure.gd")
const PersonLook := preload("res://actor/person_look.gd")
const StruckSway := preload("res://actor/struck_sway.gd")
const DT := 1.0 / 60.0
const TPS := 64.0
const WALK_MPS := 2.4
## The cells of a closed hand lie round the end of its bone, half a cell off it, and so far along what it
## holds to either side [m]. A haft may lie aslant in it, so it is the hand itself that is measured.
const HALF_FIST := CombatGear.HALF_FIST
const TOWNSPERSON := 5
## How far the middle of the left hand may be from the middle of the haft: a cell, where a hand is
## 8 of them wide [m].
const OFF := 1.0 / 128.0

var _furthest := {}
var _hardest := 0.0


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	var failures: Array[String] = []
	_hardest = _find_hardest()
	print("the hardest blow of a creature: %.2f" % _hardest)
	for key: String in CombatGear.weapon_keys():
		for who: String in ["hero", "townsperson"]:
			for body: String in ["", "scale_armor", "vest"] if who == "hero" else [""]:
				var failure := _holds(who, key, body)
				if failure != "":
					failures.append("%s with %s in %s: %s" % [who, key, body, failure])
	for part: String in _furthest:
		var told := "%s: %.1f mm off the haft at most (%s)" % [part, _furthest[part][0] * 1000.0, _furthest[part][1]]
		print(told)
		if _furthest[part][0] > OFF:
			failures.append(told)
	if _furthest.size() != 4:
		failures.append("not all was looked at: %s" % [_furthest.keys()])
	if not failures.is_empty():
		push_error("\n".join(failures))
		quit(1)
		return
	print("GOCCHA_TEST_OK")
	quit()


func _find_hardest() -> float:
	var hardest := 0.0
	for kind: String in Bodies.ROWS:
		var body: Node3D = Creature.new(kind, 0)
		root.add_child(body)
		hardest = maxf(hardest, Blow.landed(body.own_blow(), Transform3D.IDENTITY, Vector3.BACK, 0.2, 0.0, 1.0).force)
		body.free()
	return hardest


func _person(who: String) -> Node3D:
	var figure: Node3D = Figure.new(TOWNSPERSON if who == "townsperson" else 0)
	figure.auto_advance = false
	root.add_child(figure)
	if who == "townsperson":
		var look: Dictionary = PersonLook.of(TOWNSPERSON, "")
		figure.body().show_character(CharacterParts.look_key(look.parts, look.colours))
	figure.teleport(Vector3.ZERO, 0.0)
	return figure


func _holds(who: String, key: String, body: String) -> String:
	var figure := _person(who)
	figure.wear({"hand": key, "body": body, "hand_material": "iron"})
	for i in 30:
		figure.advance(DT)
	var both: bool = figure._gear.is_in_both_hands()
	var off := _off(figure)
	if both != (off <= OFF):
		figure.free()
		return "in both hands is %s, but the left hand is %.3f m off" % [both, off]
	if both:
		_stand(figure)
		_walk(figure)
		_strike(figure)
		for heavy: float in [Blow.LEAST_FORCE, _hardest]:
			for side in 8:
				_give(figure, heavy, side * TAU / 8.0)
	else:
		figure.present_combat({"phase": "strike", "heading": 0.0}, 0.0, true)
		off = _off(figure)
	figure.free()
	if not both and off <= OFF:
		return "the left hand is on it in the blow alone"
	return ""


## From the middle of the left hand to the middle of the haft, or to its end where any of the hand is past it.
func _off(figure: Node3D) -> float:
	var sk: Skeleton3D = figure.skeleton()
	var fist := sk.global_transform * sk.get_bone_global_pose(sk.find_bone("hand_l")).origin
	var weapon: MeshInstance3D = figure.weapon()
	var at := weapon.global_transform.affine_inverse() * fist
	var butt := weapon.mesh.get_aabb().position.y
	return Vector3(at.x, maxf(0.0, butt + HALF_FIST - at.y), at.z).length()


func _note(figure: Node3D, part: String, when: Variant) -> void:
	var off := _off(figure)
	if off > _furthest.get(part, [-1.0])[0]:
		_furthest[part] = [off, "%s, %s" % [figure.worn(), when]]


func _stand(figure: Node3D) -> void:
	for i in 200:
		figure.advance(DT)
		_note(figure, "standing", i)


func _walk(figure: Node3D) -> void:
	var at := Vector3.ZERO
	for pace: float in [0.6, WALK_MPS]:
		for i in 150:
			var walks := i < 100
			var heading := PI * 0.75 * float(i > 50)
			if walks:
				at += Vector3(sin(heading), 0.0, cos(heading)) * pace * DT
			figure.place(at, heading, walks)
			figure.advance(DT)
			_note(figure, "setting off, walking, turning and stopping", [pace, i])


func _strike(figure: Node3D) -> void:
	for phase: String in ["windup", "strike", "recover", "idle"]:
		for i in 41:
			if not figure.present_combat({"phase": phase, "heading": 0.0}, i / 40.0, false):
				figure.advance(DT)
			_note(figure, "its blow", [phase, i])


func _give(figure: Node3D, force: float, turn: float) -> void:
	var blow := Blow.new()
	blow.toward = Vector3.BACK.rotated(Vector3.UP, turn)
	blow.motion = (blow.toward * 0.6 + blow.toward.cross(Vector3.UP) * 0.7 + Vector3.DOWN * 0.4).normalized()
	blow.at = Vector3.UP * 0.5 - blow.toward * 0.2
	blow.force = force
	for phase: String in ["hurt", "windup"]:
		var sway := StruckSway.new()
		sway.take(4, blow, 1.0)
		figure.struck = sway
		for tick in 60:
			sway.look({"phase": phase, "phase_start_tick": 0, "phase_end_tick": 60}, tick, TPS)
			figure.present_combat({"phase": phase, "heading": 0.0}, tick / 60.0, false)
			_note(figure, "struck", [phase, force, turn, tick])
		figure.struck = null
	figure.present_combat({"phase": "idle", "heading": 0.0}, 0.0, true)
	figure.advance(DT)
