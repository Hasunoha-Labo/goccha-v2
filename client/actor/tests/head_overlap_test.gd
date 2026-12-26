extends SceneTree
## What a person wears or is made of under the neck stays out of their head (#120, #229), for the
## neck of worn_looks.json is as long as that takes (tools/art/wear.py NECK_RISE, NAPE_Y). Measured
## (head_overlap.gd) over every moment of every clip, with the head and the chest also turned as far
## as going into a turn takes them, in walks and runs with turns drawn at random, and struck from
## every side. Wearers are the protagonist in both armours, who also goes through
## every blow of their own with every weapon, and townspeople drawn at random from the parts, every
## outfit among them.
##
## LINES hold what may show, for a body that stands, one that goes, and in all else the game has it
## do. A shoulder lifted with its arm does come up beside a head that is wider than the shoulders.
## Clips no body plays yet are measured, but only printed: whoever puts one to use finds it here.
## Control that must fail: the head where v1 had it.

const Beat := preload("res://actor/attack_beat.gd")
const Blow := preload("res://actor/fall_blow.gd")
const CharacterParts := preload("res://actor/character_parts.gd")
const CombatGear := preload("res://actor/combat_gear.gd")
const CombatView := preload("res://explore/combat_view.gd")
const Creature := preload("res://actor/creature_figure.gd")
const Figure := preload("res://actor/protagonist_figure.gd")
const HeadOverlap := preload("res://actor/tests/head_overlap.gd")
const StruckSway := preload("res://actor/struck_sway.gd")
const WornBody := preload("res://actor/worn_body.gd")
const MOMENTS := 9
const BLOW: Array[String] = ["windup", "strike", "recover"]
## What may show of each part [cm]. With the head flat on the shoulders it was up to 3.3 of one that
## stands, 6.5 of one that goes and 9.5 in the rest.
const LINES := {
	"stands": {"collar": 0.2, "cape": 0.2, "shoulder": 0.2},
	"goes": {"collar": 0.2, "cape": 1.5, "shoulder": 3.5},
	"acts": {"collar": 2.0, "cape": 1.5, "shoulder": 6.5},
}
const CLIPS := {"Idle_Ready": "stands", "Run_Forward": "goes", "Attack_Jab": "acts", "Attack_Slash": "acts", "Attack_Thrust": "acts",
	"Attack_Throw": "acts", "Interact_Stow": "acts", "Interact_Reach": "acts", "Death_Collapse": "acts"}
## Paces walked [m/s], the frames of each and how many frames apart they are looked at.
const PACES: Array[float] = [0.6, 1.2, 2.4, 3.0]
const FRAMES := 80
const EVERY := 4
const TPS := 64.0

## "who, doing, part" -> [how much shows [cm], where].
var most := {}
var failures: Array[String] = []
var rng := RandomNumberGenerator.new()
var poses := 0


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	rng.seed = 120
	var began := Time.get_ticks_msec()
	_play_all()
	for key: String in most:
		var part := key.get_slice(", ", 2)
		var line: float = _line(key.get_slice(", ", 1), part)
		print("%s: %.1f cm (%s)" % [key, most[key][0], most[key][1]])
		if most[key][0] > line:
			failures.append("%s: %.1f cm shows through the head, the line is %.1f (%s)" % [key, most[key][0], line, most[key][1]])
	_the_old_neck_is_caught()
	print("%d poses, %d ms" % [poses, Time.get_ticks_msec() - began])
	if not failures.is_empty():
		push_error("%d parts show through a head:\n%s" % [failures.size(), "\n".join(failures)])
		quit(1)
		return
	print("GOCCHA_TEST_OK")
	quit()


## What may show of a part [cm].
func _line(doing: String, part: String) -> float:
	return LINES.get(doing, {}).get(part, INF)


func _play_all() -> void:
	for look: String in ["", "scale_armor", "vest"]:
		var figure := _figure()
		figure.wear({"hand": "sword", "body": look})
		_play(figure, look if look != "" else "bare")
	for ids in _people():
		var figure := _figure()
		figure.body().show_character(CharacterParts.look(ids))
		_play(figure, "people", ids)


func _the_old_neck_is_caught() -> void:
	var figure := _figure()
	figure.wear({"hand": "", "body": "scale_armor"})
	figure.advance(1.0 / 60.0)
	figure.body()._lift_head(-1.0)
	var found := HeadOverlap.new(figure).shown(figure)
	if found.is_empty():
		failures.append("control: a head flat on the shoulders is not caught")
	figure.free()


func _figure() -> Node3D:
	var figure: Node3D = Figure.new()
	figure.auto_advance = false
	root.add_child(figure)
	figure.teleport(Vector3.ZERO, 0.0)
	return figure


func _people() -> Array[Array]:
	var of := {"outfit": [], "back": [], "hair": []}
	for id: String in CharacterParts.rows():
		var slot: String = CharacterParts.rows()[id].slot
		if of.has(slot) and not CharacterParts.rows()[id].has("held"):
			of[slot].append(id)
	var out: Array[Array] = []
	for outfit: String in of.outfit:
		var ids: Array = [CharacterParts.catalog().body, outfit, of.hair[rng.randi() % of.hair.size()]]
		var back: String = of.back[rng.randi() % of.back.size()]
		out.append(ids + [back] if CharacterParts.refused(ids + [back]) == "" else ids)
	return out


func _play(figure: Node3D, who: String, ids := []) -> void:
	figure.advance(1.0 / 60.0)
	var probe := HeadOverlap.new(figure)
	var rig: Node3D = figure.body()
	for clip: String in rig.meta.data.actions:
		var length: float = rig.action_length(clip, false)
		for i in MOMENTS:
			rig.seek_action(clip, length * i / (MOMENTS - 1), false)
			_see(figure, probe, who, CLIPS.get(clip, "unused"), "%s %d/%d" % [clip, i, MOMENTS - 1], ids)
			var bank: float = Figure.BANK_MAX * (1 if rng.randi() % 2 else -1)
			var look: float = Figure.TURN_LOOK_MAX * (1 if rng.randi() % 2 else -1)
			var turns := {}
			for bone: String in Figure.BANK_BONES:
				turns[bone] = Quaternion(Vector3.UP, look * Figure.LOOK_BONES[bone]) * Quaternion(Vector3.BACK, bank * Figure.BANK_BONES[bone])
			rig.pose.rotate_model_space(turns, PackedStringArray())
			_see(figure, probe, who, CLIPS.get(clip, "unused"), "%s %d/%d turned" % [clip, i, MOMENTS - 1], ids)
	var at := Vector3.ZERO
	var heading := 0.0
	for pace in PACES:
		var turn := rng.randf_range(-4.0, 4.0)
		for i in FRAMES:
			heading += turn / 60.0
			at += Vector3(sin(heading), 0.0, cos(heading)) * pace / 60.0
			figure.place(at, heading)
			figure.advance(1.0 / 60.0)
			if i % EVERY == 0:
				_see(figure, probe, who, "goes", "%.1f m/s, frame %d, turning %.1f rad/s" % [pace, i, turn], ids)
	if ids.is_empty():
		_strike(figure, probe, who)
	var striker: Node3D = Creature.new("cave_bat", 0)
	root.add_child(striker)
	var blow: Blow = Blow.landed(striker.own_blow(), Transform3D.IDENTITY, Vector3.BACK, CombatView.HERO_GIRTH, CombatView.HERO_LOW, CombatView.HERO_CHEST)
	striker.free()
	for side in 8:
		var sway := StruckSway.new()
		sway.take(0, blow.turned(side * TAU / 8), 1.0)
		sway.stop(0, CombatView.HOLDS.hurt * TPS)
		for tick in 40:
			var row := {"observed_id": 0, "heading": 0.0, "phase": "hurt" if tick < 10 else "idle", "phase_start_tick": 0}
			sway.look(row, tick, TPS)
			figure.struck = sway
			if not figure.present_combat(row, tick / 10.0, tick == 0):
				figure.advance(1.0 / TPS)
			if tick % 3 == 0:
				_see(figure, probe, who, "acts", "struck from %d, tick %d" % [side * 45, tick], ids)
		figure.struck = null
	figure.free()


## Every move of what one hand holds and of what both do, each after the one before it.
func _strike(figure: Node3D, probe: HeadOverlap, who: String) -> void:
	var worn: Dictionary = figure.worn()
	for weapon: String in CombatGear.weapon_keys():
		figure.wear({"hand": weapon, "body": worn.body})
		for turn in Beat.moves(figure._gear.parts, figure._gear.is_in_both_hands()).size() + 1:
			for i in BLOW.size() * MOMENTS:
				var phase := BLOW[i / MOMENTS]
				figure.present_combat({"observed_id": 0, "heading": 0.0, "phase": phase, "phase_start_tick": turn * 10 + i / MOMENTS}, float(i % MOMENTS) / (MOMENTS - 1), turn + i == 0)
				_see(figure, probe, who, "acts", "%s, %s %s %d/%d" % [weapon, figure._last_move, phase, i % MOMENTS, MOMENTS - 1], [])
	figure.wear(worn)


func _see(figure: Node3D, probe: HeadOverlap, who: String, doing: String, label: String, ids: Array) -> void:
	poses += 1
	var found := probe.shown(figure)
	for part: String in found:
		var key := "%s, %s, %s" % [who, doing if doing != "unused" else label.get_slice(" ", 0) + " (unused)", part]
		if found[part] * 100.0 > most.get(key, [0.0])[0]:
			most[key] = [found[part] * 100.0, " ".join([label] + ids.slice(1))]
