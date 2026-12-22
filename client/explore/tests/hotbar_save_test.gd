extends "save_stage.gd"
## The quick slots a journey is saved with, through the real keys, clicks, F5 and F9.
const CladBeetle := preload("res://explore/tests/clad_beetle.gd")
const WorldPort := preload("res://explore/world_port.gd")
const ARMOUR := "鱗鎧"


func _cases() -> Array:
	return [_arranged, _same_looking]


func _slot(index: int) -> Vector2:
	return _ui().hotbar.slots[index].get_global_rect().get_center()


## Points at the piece in the open bag and presses the digit of slot `index`.
func _register(id: int, index: int) -> void:
	var motion := InputEventMouseMotion.new()
	motion.position = _ui().find_child("Item%d" % id, true, false).get_global_rect().get_center()
	root.push_input(motion, true)
	drive.tap(KEY_0 + (index + 1) % 10)


## Worn, swapped, put in the last slot and taken off by hand; then the same play goes on with the
## first keys after the load, before any frame has passed.
func _arranged() -> String:
	await _open("arranged")
	await _take_all()
	var first := _bound()
	var sword := _named("鉄製の剣")
	var vest := _named("鉄製の胸当て")
	if first.count(0) > 5 or not first.has(sword) or not first.has(vest):
		return "the supplies did not fill the slots: %s" % [first]
	drive.tap(KEY_1 + first.find(sword))
	drive.tap(KEY_TAB)
	await _settle()
	if not _row(sword).equipped:
		return "the digit did not put the sword on"
	_register(vest, 9)
	await _settle()
	drive.tap(KEY_TAB)
	await _settle()
	# Off by hand: a worn piece and a supply. What lies in the bag must not slip back in.
	var salve := _named("薬草軟膏")
	for id: int in [salve, _named("鉄製の槍")]:
		drive.click(MOUSE_BUTTON_RIGHT, _slot(_ui().hotbar.bound.find(id)))
	await _settle()
	var bound := _bound()
	var removed := _off()
	if bound[9] != vest or bound.has(salve) or bound.count(0) < 2 or removed.size() != 2:
		return "not the arrangement to save: %s, off %s" % [bound, removed]
	var seen := _seen()
	var failure := _save()
	if failure != "":
		return failure
	# Undo all of it, then go back.
	for index in 10:
		drive.click(MOUSE_BUTTON_RIGHT, _slot(index))
	drive.view.port.bag_action(sword, "unequip", -1, -1)
	await _settle()
	if _bound().count(0) != 10 or _row(sword).equipped:
		return "the later play changed nothing"
	failure = await _load()
	if failure != "":
		return failure
	if _bound() != bound or _off() != removed or _seen() != seen:
		return "loaded %s, off %s, instead of %s, off %s" % [_bound(), _off(), bound, removed]
	drive.tap(KEY_0)
	if not _row(vest).equipped or not drive.view.port.refusals.is_empty():
		return "the first digit after the load did not wear the vest"
	# The slots of worn pieces leave them on.
	for id: int in [sword, vest]:
		var failed := await _idle(bound.find(id))
		if failed != "" or not _row(id).equipped:
			return "pressed while worn: %s" % failed
	for i in 3:
		await _settle()
	if _bound() != bound:
		return "the slots filled themselves: %s" % [_bound()]
	# Taken off by hand after a load and saved again, it stays off; put back by hand, it stays.
	drive.click(MOUSE_BUTTON_RIGHT, _slot(9))
	drive.tap(KEY_TAB)
	await _settle()
	_register(salve, 4)
	await _settle()
	drive.tap(KEY_TAB)
	failure = _save()
	if failure == "":
		failure = await _load()
	if failure != "":
		return failure
	await _settle()
	if _bound().has(vest) or _bound()[4] != salve or not _row(vest).equipped:
		return "after the second load: %s" % [_bound()]
	return ""


## The armour of the departure and one the beetle wore look and read alike. Each slot keeps its own.
func _same_looking() -> String:
	var shipped := WorldPort.content_root
	var failure := CladBeetle.put(dir.get_current_dir())
	if failure == "":
		failure = await _two_alike()
	WorldPort.content_root = shipped
	return failure


func _two_alike() -> String:
	await _open("alike")
	# Both suits and all the supplies would be too heavy.
	var failure := await _take(["鉄製の剣", "鉄製の" + ARMOUR])
	if failure != "":
		return failure
	var mine := _named("鉄製の" + ARMOUR)
	var port: RefCounted = drive.view.port
	drive.tap(KEY_1 + _bound().find(_named("鉄製の剣")))
	var foe: Dictionary = port.objects.combatants[1]
	drive.face(Vector2(foe.position - port.snapshot.player.position))
	drive.hold(KEY_UP, true)
	for i in 400:
		if port.query_attack(foe.observed_id) == "":
			drive.hold(KEY_UP, false)
			drive.tap(KEY_J)
		drive.frame(TICK)
		if port.objects.combatants[1].phase == "fallen":
			break
	drive.hold(KEY_UP, false)
	var drops: Array = port.events.filter(func(e: Dictionary) -> bool: return e.kind == "loot_dropped")
	if drops.size() != 1 or port.pick_up(drops[0].observed_id) != "":
		return "no armour from the beetle: %s" % [drops]
	var theirs: int = drops[0].observed_id
	await _settle()
	if _row(theirs).is_empty() or _row(theirs).appearance != _row(mine).appearance:
		return "the two pieces do not look alike: %s / %s" % [_row(mine), _row(theirs)]
	# The later one first, so neither the order in the bag nor the look can tell them apart.
	drive.tap(KEY_TAB)
	await _settle()
	_register(theirs, 0)
	_register(mine, 8)
	await _settle()
	drive.tap(KEY_TAB)
	await _settle()
	var bound := _bound()
	if bound[0] != theirs or bound[8] != mine:
		return "not the slots to save: %s" % [bound]
	var hidden := _row(theirs)
	failure = _save()
	if failure == "":
		failure = await _load()
	if failure != "":
		return failure
	if _bound() != bound or _row(theirs) != hidden:
		return "loaded %s, %s" % [_bound(), _row(theirs)]
	for pair: Array in [[KEY_1, theirs, mine], [KEY_9, mine, theirs]]:
		drive.tap(pair[0])
		await _settle()
		if not _row(pair[1]).equipped or _row(pair[2]).equipped:
			return "slot %s put on the other piece" % OS.get_keycode_string(pair[0])
	return ""
