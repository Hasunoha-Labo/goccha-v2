extends SceneTree
## What the protagonist wears, driven only by public looks (worn_look.gd): the weapon in hand
## at its socket, gone when unequipped, and the same again when equipped anew. Expected poses
## come from the motion metadata, read here.

const CombatGear := preload("res://actor/combat_gear.gd")
const Figure := preload("res://actor/protagonist_figure.gd")
const HandHold := preload("res://actor/hand_hold.gd")
const Parts := preload("res://actor/weapon_parts.gd")
const WornLook := preload("res://actor/worn_look.gd")
const ItemLook := preload("res://explore/item_look.gd")
const MaterialLooks := preload("res://explore/material_looks.gd")
const Screen := preload("res://explore/tests/drawn_screen.gd")
const META_PATH := "res://assets/v1/actors/actor_player_wanderer_motion_meta.json"
const DT := 1.0 / 60.0
const EPS := 0.0005
## Below gait.gd's 0.8 m/s the walk swing has its full weight.
const WALK_MPS := 0.6
const SWORD := {"hand": "sword", "body": ""}
const BARE := {"hand": "", "body": ""}

var meta: Dictionary
var cases := 0


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	meta = JSON.parse_string(FileAccess.get_file_as_string(META_PATH))
	var checks: Array[Callable] = [
		_bag_rows_give_the_look_by_slot_only,
		_the_players_combat_row_is_the_look_while_there_is_one,
		_unseen_or_unknown_gear_clears_what_was_worn,
		_nothing_in_hand_shows_no_weapon,
		_every_weapon_hangs_by_the_one_hold_rule,
		_unequip_and_equip_return_the_same_gear,
		_right_hand_swings_only_when_empty,
		_equip_while_paused_shows_at_once,
		_what_it_is_made_of_shows_only_once_known,
		_the_blow_that_broke_it_was_a_whole_one,
		_what_breaks_stays_on_and_looks_broken,
		_combat_poses_with_the_worn_weapon,
	]
	for check in checks:
		var failure: String = check.call()
		cases += 1
		if failure != "":
			push_error("%s: %s" % [check.get_method(), failure])
			quit(1)
			return
	print("gear checks ran: %d" % cases)
	if cases != checks.size():
		push_error("only %d of %d gear checks ran" % [cases, checks.size()])
		quit(1)
		return
	print("GOCCHA_TEST_OK")
	quit()


func _figure(look: Dictionary) -> Node3D:
	var figure: Node3D = Figure.new()
	figure.auto_advance = false
	root.add_child(figure)
	figure.teleport(Vector3.ZERO, 0.0)
	figure.wear(look)
	figure.advance(DT)
	return figure


func _done(figure: Node3D, failure: String) -> String:
	figure.free()
	return failure


func _bag_rows_give_the_look_by_slot_only() -> String:
	var row := func(slot: String, look: String, worn: bool, name: String) -> Dictionary:
		return {"slot": slot, "appearance": look, "equipped": worn, "name": name, "observed_id": 3}
	var iron := {"items": [row.call("hand", "sword", true, "鉄製の剣"), row.call("body", "vest", true, "胸当て")]}
	var adamant := {"items": [row.call("hand", "sword", true, "アダマンタイト製の剣"), row.call("body", "vest", true, "?")]}
	if WornLook.from_bag(iron) != {"hand": "sword", "body": "vest"}:
		return "equipped rows give %s" % WornLook.from_bag(iron)
	if WornLook.from_bag(iron) != WornLook.from_bag(adamant):
		return "the look depends on more than slot and appearance"
	var carried := {"items": [row.call("hand", "spear", false, "槍"), row.call("head", "helm", true, "兜")]}
	if WornLook.from_bag(carried) != BARE:
		return "carried or undrawn rows give %s" % WornLook.from_bag(carried)
	var silver: Dictionary = row.call("hand", "sword", true, "銀製の剣").merged({"identified": true, "material": "silver"})
	if WornLook.from_bag({"items": [silver]}) != {"hand": "sword", "body": "", "hand_material": "silver"}:
		return "a known silver sword gives %s" % WornLook.from_bag({"items": [silver]})
	if WornLook.from_bag({"items": [silver.merged({"identified": false}, true)]}) != SWORD:
		return "a row that says it is unidentified gave its material away"
	for broken: Variant in [null, {}, {"items": null}, {"items": [7, {"equipped": true, "slot": "hand"}]}]:
		if WornLook.from_bag(broken) != BARE:
			return "malformed bag %s gives %s" % [broken, WornLook.from_bag(broken)]
	return ""


func _the_players_combat_row_is_the_look_while_there_is_one() -> String:
	var worn := {"slot": "hand", "appearance": "sword", "equipped": true}
	var bag := {"items": [worn, {"slot": "body", "appearance": "vest", "equipped": true}]}
	var foe := {"observed_id": 7, "weapon": "spear", "armor": "scale_armor"}
	var hero := {"observed_id": 0, "weapon": "spear", "armor": "scale_armor"}
	var known := {"items": [worn.merged({"identified": true, "material": "silver"})]}
	var gone := {"durability": {"points": 0, "max": 40, "condition": "broken"}}
	var broken := {"items": [known.items[0].merged(gone), bag.items[1].merged(gone)]}
	var cases_in := [
		["a known sword in the player's row", {"bag": known, "combatants": [hero.merged({"weapon": "sword"}, true)]},
			{"hand": "sword", "body": "scale_armor", "hand_material": "silver"}],
		["another look than the bag's", {"bag": known, "combatants": [hero]}, {"hand": "spear", "body": "scale_armor"}],
		["a broken sword and vest, which the player's row leaves out", {"bag": broken, "combatants": [{"observed_id": 0, "weapon": "", "armor": ""}]},
			{"hand": "sword", "body": "vest", "hand_material": "silver", "hand_broken": true, "body_broken": true}],
		["a broken sword without combat rows", {"bag": broken},
			{"hand": "sword", "body": "vest", "hand_material": "silver", "hand_broken": true, "body_broken": true}],
		["another look than the broken one's", {"bag": broken, "combatants": [hero]}, {"hand": "spear", "body": "scale_armor"}],
		["no combat rows", {"bag": bag}, {"hand": "sword", "body": "vest"}],
		["another combatant's row", {"bag": bag, "combatants": [foe]}, {"hand": "sword", "body": "vest"}],
		["the player's row", {"bag": bag, "combatants": [foe, hero]}, {"hand": "spear", "body": "scale_armor"}],
		["a weapon left out that is whole in the bag", {"bag": bag, "combatants": [hero.merged({"weapon": ""}, true)]}, {"hand": "", "body": "scale_armor"}],
		["a malformed armor", {"bag": bag, "combatants": [hero.merged({"armor": null}, true)]}, {"hand": "spear", "body": ""}],
		["a row without gear", {"bag": bag, "combatants": [{"observed_id": 0}]}, BARE],
		["no rows at all", {}, BARE],
	]
	for case: Array in cases_in:
		if WornLook.observed(case[1]) != case[2]:
			return "%s gives %s, expected %s" % [case[0], WornLook.observed(case[1]), case[2]]
	return ""


## Gear already on the figure goes as soon as its row is gone or names a look without a model,
## and the other slot stays.
func _unseen_or_unknown_gear_clears_what_was_worn() -> String:
	for next: Dictionary in [BARE, {"hand": "undisclosed", "body": "undisclosed"}, {"hand": "salve", "body": "sword"}]:
		var figure := _figure({"hand": "spear", "body": "scale_armor"})
		if figure.weapon() == null or figure.worn().body != "scale_armor":
			return _done(figure, "known gear is not shown: %s" % figure.worn())
		figure.wear(next)
		figure.advance(DT)
		if figure.weapon() != null or _weapons(figure) != 0 or figure.worn().body != "":
			return _done(figure, "%s left %s" % [next, figure.worn()])
		figure.free()
	var half := _figure({"hand": "spear", "body": "scale_armor"})
	half.wear({"hand": "undisclosed", "body": "scale_armor"})
	half.advance(DT)
	if half.weapon() != null or half.worn().body != "scale_armor":
		return _done(half, "hiding the weapon changed the armour: %s" % half.worn())
	return _done(half, "")


func _nothing_in_hand_shows_no_weapon() -> String:
	var figure := _figure(BARE)
	if figure.weapon() != null or figure.worn().hand != "":
		return _done(figure, "an empty hand shows %s" % figure.worn())
	if _weapons(figure) != 0:
		return _done(figure, "an empty hand left %d weapon nodes" % _weapons(figure))
	return _done(figure, "")


func _every_weapon_hangs_by_the_one_hold_rule() -> String:
	var socket: Dictionary = meta.runtime_sockets.weapon
	for key: String in CombatGear.weapon_keys():
		var figure := _figure({"hand": key, "body": ""})
		var held: Node3D = figure.weapon()
		var mount := held.get_parent() if held != null else null
		if not mount is BoneAttachment3D or mount.bone_name != socket.bone:
			return _done(figure, "the ready %s should hang from bone %s" % [key, socket.bone])
		var hand: HandHold.Hand = figure._gear.hand()
		var expected := HandHold.place(hand, Parts.thing(key))
		if not held.transform.is_equal_approx(expected):
			return _done(figure, "ready %s at %s, HandHold.place %s" % [key, held.transform, expected])
		if not (held.transform * Parts.grip(key)).is_equal_approx(hand.palm):
			return _done(figure, "%s grip lands at %s, palm %s" % [key, held.transform * Parts.grip(key), hand.palm])
		figure.free()
	return ""


func _unequip_and_equip_return_the_same_gear() -> String:
	var figure := _figure(SWORD)
	var first: Transform3D = figure.weapon().transform
	figure.wear(BARE)
	figure.advance(DT)
	if figure.weapon() != null or _weapons(figure) != 0:
		return _done(figure, "unequipping left a weapon")
	figure.wear(SWORD)
	figure.advance(DT)
	if figure.weapon() == null or not figure.weapon().transform.is_equal_approx(first) or _weapons(figure) != 1:
		return _done(figure, "re-equipping gives %d weapons" % _weapons(figure))
	return _done(figure, "")


## Walking (where v1's gait swings free arms), the right arm leaves its grip pose only
## empty-handed; the left arm swings the same either way. At a run the clip plays alone.
func _right_hand_swings_only_when_empty() -> String:
	var held := _walk_arms(SWORD)
	var empty := _walk_arms(BARE)
	var right := 0.0
	var left := 0.0
	for i in held.size():
		right = maxf(right, held[i].r.angle_to(empty[i].r))
		left = maxf(left, held[i].l.angle_to(empty[i].l))
	if right < deg_to_rad(5.0) or left > deg_to_rad(1.0):
		return "walking empty-handed moves the right arm %.1f deg and the left %.1f deg off the armed walk" % [rad_to_deg(right), rad_to_deg(left)]
	return ""


## Upper-arm rotations relative to the chest over a straight walk.
func _walk_arms(look: Dictionary) -> Array[Dictionary]:
	var figure := _figure(look)
	var skeleton: Skeleton3D = figure.skeleton()
	var bones := {"r": skeleton.find_bone("arm_r_up"), "l": skeleton.find_bone("arm_l_up")}
	var chest := skeleton.find_bone("chest")
	var position := Vector3.ZERO
	var out: Array[Dictionary] = []
	for i in 150:
		position += Vector3(0, 0, 1) * WALK_MPS * DT
		figure.place(position, 0.0)
		figure.advance(DT)
		var frame := {}
		for side: String in bones:
			var local := skeleton.get_bone_global_pose(chest).affine_inverse() * skeleton.get_bone_global_pose(bones[side])
			frame[side] = local.basis.get_rotation_quaternion()
		out.append(frame)
	figure.free()
	return out


func _equip_while_paused_shows_at_once() -> String:
	var figure := _figure(BARE)
	figure.paused = true
	figure.wear(SWORD)
	figure.advance(DT)
	if figure.weapon() == null:
		return _done(figure, "equipping while paused does not show the sword")
	figure.wear(BARE)
	figure.advance(DT)
	if figure.weapon() != null:
		return _done(figure, "unequipping while paused leaves the sword")
	return _done(figure, "")


## A broken weapon lands where what is left of it ends, but the blow that broke it landed as a whole
## one's, which is asked for once the hand shows it broken.
func _the_blow_that_broke_it_was_a_whole_one() -> String:
	for weapon: String in CombatGear.weapon_keys():
		var held := {"hand": weapon, "body": ""}
		var broken := held.merged({"hand_broken": true})
		var figure := _figure(broken)
		var left: Mesh = figure.weapon().mesh
		var last: Dictionary = figure.own_blow(weapon)
		var after: Dictionary = figure.own_blow()
		if figure.weapon().mesh != left:
			return _done(figure, "the broken %s looks whole after its blow is read" % weapon)
		figure.wear(held)
		figure.advance(DT)
		if last != figure.own_blow() or last == after:
			return _done(figure, "the %s that breaks lands %s, broken %s, whole %s" % [weapon, last, after, figure.own_blow()])
		# One that falls in the tick its weapon breaks is not dressed again before it lies.
		figure.wear(broken)
		figure.own_blow(weapon)
		if figure.weapon().mesh != left:
			return _done(figure, "the %s that broke still looks whole" % weapon)
		figure.free()
	return ""


## A piece that breaks stays where it is as what is left of it, in the colours of a broken one, and is
## itself again when mended. The rest of the body, the cape over the armour with it, keeps its own.
func _what_breaks_stays_on_and_looks_broken() -> String:
	for metal: String in ["", "iron", "obsidian", "silver"]:
		for armour: String in ["scale_armor", "vest"]:
			var whole := {"hand": "sword", "body": armour, "hand_material": metal, "body_material": metal}
			var figure := _figure(whole)
			var body: Mesh = figure.body_mesh().mesh
			var before := _drawn(figure)
			figure.wear(whole.merged({"hand_broken": true, "body_broken": true}))
			figure.advance(DT)
			var after := _drawn(figure)
			if figure.worn() != {"hand": "sword", "body": armour} or figure.body_mesh().mesh == body \
					or figure.weapon().mesh != ItemLook.mesh("sword", metal, true):
				return _done(figure, "%s and a sword of '%s' that broke show %s" % [armour, metal, figure.worn()])
			for part: String in after:
				if before.has(part) and (after[part] == before[part]) != part.begins_with("body/"):
					return _done(figure, "%s of '%s' %s when it breaks" % [part, metal, "stays" if after[part] == before[part] else "changes"])
			if not after.keys().any(func(part: String) -> bool: return part.begins_with(armour + "/mat_")) or not after.has("body/red"):
				return _done(figure, "what is left is %s" % [after.keys()])
			figure.wear(whole)
			figure.advance(DT)
			if _drawn(figure) != before or figure.body_mesh().mesh != body:
				return _done(figure, "mended, it keeps the broken look")
			figure.free()
	return ""


## The material of every surface of the body and the weapon.
func _drawn(figure: Node3D) -> Dictionary:
	var out := {}
	for part: MeshInstance3D in [figure.body_mesh(), figure.weapon()]:
		for surface in part.mesh.get_surface_count():
			var paint := part.get_active_material(surface)
			var name := "weapon/" + paint.resource_name if part == figure.weapon() else (part.mesh as ArrayMesh).surface_get_name(surface)
			out[name] = paint
	return out


## Told while it is worn, the metal shows at once on the blade and the plates, and on nothing else.
## Whatever is worn next, nothing of it stays.
func _what_it_is_made_of_shows_only_once_known() -> String:
	var paints := func(figure: Node3D) -> Array:
		var body: MeshInstance3D = figure.body_mesh()
		return [Screen.paints(figure.weapon().mesh, figure.weapon()), Screen.paints(body.mesh, body)]
	for armour: String in ["scale_armor", "vest"]:
		var unknown := {"hand": "sword", "body": armour}
		var figure := _figure(unknown)
		var plain: Array = paints.call(figure)
		figure.wear(unknown.merged({"hand_material": "bronze", "body_material": "mithril"}))
		figure.advance(DT)
		var bronze: String = paints.call(figure)[0]
		var mithril: String = paints.call(figure)[1]
		for told: Array in [[bronze, "bronze"], [mithril, "mithril"]]:
			if not told[0].contains(MaterialLooks.of(told[1]).base.to_html()):
				return _done(figure, "%s of %s is drawn %s" % [armour, told[1], told[0]])
		if figure.weapon() == null or _weapons(figure) != 1:
			return _done(figure, "the sword left the hand")
		# The skin and the clothes under the armour keep their own colours.
		var before: PackedStringArray = plain[1].split(" ")
		var after := mithril.split(" ")
		if range(before.size()).filter(func(i: int) -> bool: return before[i] == after[i]).size() < 10:
			return _done(figure, "the metal of the armour coloured the body: %s" % mithril)
		for next: Dictionary in [{"hand": "spear", "body": "scale_armor"}, {"hand": "spear", "body": "vest"}, unknown]:
			figure.wear(next)
			figure.advance(DT)
			var fresh := _figure(next)
			var same: bool = paints.call(figure) == paints.call(fresh)
			fresh.free()
			if not same:
				return _done(figure, "%s after %s keeps some of its metal" % [next, armour])
		if paints.call(figure) != plain:
			return _done(figure, "the unknown %s is not drawn as before" % armour)
		figure.free()
	return ""


func _combat_poses_with_the_worn_weapon() -> String:
	var row := {"observed_id": 0, "phase": "windup", "heading": 0.0}
	var known := CombatGear.weapon_keys()
	var pairs := [["", "Attack_Jab"], ["undisclosed", "Attack_Jab"]]
	for weapon: String in known:
		pairs.append([weapon, CombatGear.clip_of(weapon)])
	for pair: Array in pairs:
		var figure := _figure({"hand": pair[0], "body": ""})
		figure.present_combat(row, 0.3, true)
		if figure.observe().clip != pair[1] or (figure.weapon() != null) != (pair[0] in known):
			return _done(figure, "'%s' winds up with %s, %s" % [pair[0], figure.observe().clip, figure.worn()])
		figure.free()
	return ""


func _weapons(figure: Node3D) -> int:
	return figure.skeleton().find_children("Weapon", "MeshInstance3D", true, false).size()
