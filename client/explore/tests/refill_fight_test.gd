extends "save_stage.gd"
## The salve on 2 is drunk after a fight and the armour a beetle wore is taken from its body: 2 must
## not become the armour. One record is made beside the full body and one after taking; each comes
## back with its own body, bag, slots and camera, and the armour is never in two places.

const CladBeetle := preload("res://explore/tests/clad_beetle.gd")


func _cases() -> Array:
	return [_after_a_fight]


func _after_a_fight() -> String:
	var failure := CladBeetle.put(dir.get_current_dir())
	if failure != "":
		return failure
	await _open("fight")
	failure = await _take(["鉄製の剣", "薬草軟膏"])
	if failure != "":
		return failure
	var port: RefCounted = drive.view.port
	drive.tap(KEY_1)
	await _settle()
	drive.face(_toward_foe())
	drive.hold(KEY_UP, true)
	if not _until_windup(240):
		return "no opponent"
	drive.hold(KEY_UP, false)
	for i in 300:
		drive.frame(TICK)
		if port.objects.combatants[0].hp < port.objects.combatants[0].max_hp:
			break
	drive.face(_toward_foe())
	drive.hold(KEY_UP, true)
	for i in 600:
		if port.query_attack(_foe().observed_id) == "":
			drive.hold(KEY_UP, false)
			drive.tap(KEY_J)
		drive.frame(TICK)
		if _foe().phase == "fallen":
			break
	drive.hold(KEY_UP, false)
	await _settle()
	var hp: int = port.objects.combatants[0].hp
	drive.tap(KEY_2)
	await _settle()
	if port.objects.combatants[0].hp <= hp or _named("薬草軟膏") != 0:
		return "the salve was not drunk: %d HP, then %s" % [hp, port.objects.combatants[0]]
	var body: int = _foe().observed_id
	var offer: Dictionary = port.query_loot(body)
	if offer.reason != "" or offer.items.size() != 1 or offer.items[0].identified or offer.items[0].has("refill_key"):
		return "not one armour nobody knows on the body: %s" % [offer]
	var armour: int = offer.items[0].observed_id
	failure = await _idle(1)
	if failure != "":
		return failure
	# Beside the full body.
	var slot := current_scene.get_node("JourneySave")
	var full: String = slot.path
	failure = _save()
	if failure != "":
		return failure
	var before := _moment()
	if port.loot_action(body, armour, "take") != "":
		return "the armour was not taken: %s" % [port.refusals]
	await _settle()
	var taken := _moment()
	if _places(armour) != 1 or _row(armour).is_empty() or _row(armour).identified \
			or _bound()[1] != 0 or _shows(1) != ["×0", true] or not _bound().has(armour):
		return "after taking %s, %s, %s" % [_row(armour), _shows(1), _bound()]
	failure = await _idle(1)
	if failure != "":
		return failure
	# After taking, in a record of its own.
	var emptied := full + ".taken"
	slot.path = emptied
	failure = _save()
	for turn: Array in [[full, before, 1], [emptied, taken, 0], [full, before, 1]]:
		if failure != "":
			return failure
		current_scene.get_node("JourneySave").path = turn[0]
		failure = await _load()
		if failure != "":
			return failure
		port = drive.view.port
		await _settle()
		if _moment() != turn[1] or port.query_loot(body).items.size() != turn[2] or _places(armour) != 1:
			return "%s came back with %s\ninstead of %s" % [turn[0].get_file(), _moment(), turn[1]]
		failure = await _idle(1)
		if failure == "" and turn[2] == 0:
			for attempt: Array in [[armour, "take"], [armour, "take_equip"], [0, "take_all"]]:
				if port.loot_action(body, attempt[0], attempt[1]) != "unavailable":
					failure = "%s took from the emptied body" % [attempt]
	if failure != "":
		return failure
	# Taken again from the body as it was: still one armour, and 2 still waits for a salve.
	if port.loot_action(body, armour, "take") != "":
		return "the armour of the first record was not taken"
	await _settle()
	if _places(armour) != 1 or _bound()[1] != 0 or _shows(1) != ["×0", true]:
		return "taken again: %s, %s" % [_shows(1), _bound()]
	return await _idle(1)


## The bag, the slots, what the slots show, the camera and what the body offers.
func _moment() -> Array:
	var port: RefCounted = drive.view.port
	return [port.objects.bag, _bound(), _off(), range(10).map(_shows), drive.view.camera.state(),
			port.query_loot(_foe().observed_id)]


## Where the armour is: the bag, the ground and the body together.
func _places(id: int) -> int:
	var port: RefCounted = drive.view.port
	var rows: Array = port.objects.bag.items + port.objects.items.filter(func(item: Dictionary) -> bool:
		return item.get("visible", true))
	return rows.filter(func(item: Dictionary) -> bool: return item.observed_id == id).size()
