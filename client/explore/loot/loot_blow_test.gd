extends "loot_journey.gd"
## An armour the beetle wore and the next fight. The record kept beside the full body is played on
## three times. Once the armour is left where it fell, once it is put on from the window's own
## menu: each time the traveller goes down the nearest stairs and lets the creature below strike
## once. Both set out from the same moment, so the blow differs only by what is worn, and the worn
## armour takes some of it. The third time the armour is taken into the bag, carried down the
## stairs and brought back up.

const CryptByStart := preload("res://explore/tests/crypt_by_start.gd")
const ARMOUR := "scale_armor"


func _cases() -> Array:
	return [_the_next_blow]


func _the_next_blow() -> String:
	var failure := CladBeetle.put(dir.get_current_dir(), CladBeetle.alone_in_the_crypt())
	if failure != "":
		return failure
	await _open("blow")
	_listen()
	failure = await _take(["鉄製の剣", "薬草軟膏"])
	if failure != "":
		return failure
	var fell: Array = await _fell()
	if fell[1] != "":
		return fell[1]
	var body: int = fell[0]
	failure = await _open_body(body)
	if failure != "":
		return failure
	var rows: Array = _loot().loot.rows
	if rows.size() != 1 or rows[0].look != ARMOUR or not rows[0].offers(LootRows.TAKE_EQUIP):
		return "not one armour to wear on the body: %s" % [drive.view.port.query_loot(body)]
	var armour: int = rows[0].id
	failure = _save()
	if failure != "":
		return failure
	var kept := _moment()

	# Left on the body: the window closes behind the traveller, and the blow below lands bare.
	var bare: Variant = _blow_below()
	if bare is String:
		return "leaving the armour: %s" % bare
	if drive.view.port.objects.combatants[0].armor != "" or not _row(armour).is_empty():
		return "the armour came along unasked: %s" % [drive.view.port.objects.combatants[0]]

	failure = await _load_from(current_scene.get_node("JourneySave").path)
	if failure != "":
		return failure
	if _moment() != kept or _places(armour) != 1:
		return "the record came back as %s\ninstead of %s" % [_moment(), kept]
	failure = await _open_body(body)
	if failure != "":
		return "after the load: %s" % failure
	failure = await _choose(armour, LootPanel.LABELS[LootRows.TAKE_EQUIP])
	if failure != "":
		return failure
	var port: RefCounted = drive.view.port
	if port.objects.combatants[0].armor != ARMOUR or not _row(armour).get("equipped", false) or _places(armour) != 1:
		return "the armour is not worn once: %s, %s" % [port.objects.combatants[0], _row(armour)]
	var worn: Variant = _blow_below()
	if worn is String:
		return "wearing the armour: %s" % worn
	if port.objects.combatants[0].armor != ARMOUR or _places(armour) != 1:
		return "the armour did not come down the stairs: %s" % [port.objects.combatants[0]]
	print("the next blow: %d bare, %d in the beetle's armour" % [bare, worn])
	if worn >= bare:
		return "the armour took nothing off the next blow: %d bare, %d worn" % [bare, worn]

	# The same record a second time: taken into the bag, down the stairs and up again.
	failure = await _load_from(current_scene.get_node("JourneySave").path)
	if failure != "":
		return failure
	if _moment() != kept or _places(armour) != 1:
		return "the record came back the second time as %s\ninstead of %s" % [_moment(), kept]
	failure = await _open_body(body)
	if failure != "":
		return "after the second load: %s" % failure
	failure = await _choose(armour, LootPanel.LABELS[LootRows.TAKE])
	if failure != "":
		return failure
	port = drive.view.port
	var carried := _row(armour)
	if carried.is_empty() or carried.equipped or _places(armour) != 1:
		return "the armour is not in the bag once: %s" % [carried]
	failure = _descend()
	if failure != "":
		return "carrying the armour down: %s" % failure
	_stairs()
	var lying: Array = port.objects.items.filter(func(item: Dictionary) -> bool: return item.observed_id == armour)
	if port.stairs.return_at != null or _row(armour) != carried or not lying.is_empty():
		return "the armour did not come back up the stairs: %s, lying %s, way back %s" % [
				_row(armour), lying, port.stairs.return_at]
	return ""


## Shift+. as the player presses it.
func _stairs() -> void:
	for pressed in [true, false]:
		var key := InputEventKey.new()
		key.physical_keycode = KEY_PERIOD
		key.shift_pressed = true
		key.pressed = pressed
		root.push_input(key)
	drive.frame(0.0)


## To the nearest stairs and down them, or what went wrong. The walk there is the world's own
## order to a place, as floor_save_test gives it; the way there is not what is shown here.
func _descend() -> String:
	var port: RefCounted = drive.view.port
	if not port.move_to(port.landmark_point() + Vector3(0, 0, 4)):
		return "no way to the light"
	var gate := {}
	for i in 600:
		drive.frame(16 * TICK)
		if gate.is_empty():
			gate = Driver.nearest_gate(port)
			if not gate.is_empty():
				port.move_to(port.point(gate.position, 0))
		if port.stairs.available:
			break
	if not port.stairs.available:
		return "never reached the stairs"
	if _loot().visible:
		return "the body's window came along to the stairs"
	_stairs()
	return "" if port.stairs.return_at != null else "the stairs led nowhere"


## Down to the creature in the crypt and up to it until it winds up, then still: the health its one
## blow costs, or what went wrong.
func _blow_below() -> Variant:
	var failure := _descend()
	if failure != "":
		return failure
	var port: RefCounted = drive.view.port
	failure = CryptByStart.go(port, CryptByStart.DOWN[0], drive.frame.bind(TICK))
	if failure != "":
		return failure
	_stairs()
	failure = CryptByStart.go(port, CryptByStart.BATS, drive.frame.bind(TICK))
	if failure != "":
		return failure
	var fighters: Array = port.objects.combatants
	if fighters.size() != 2 or fighters[1].phase == "fallen":
		return "nobody waits below: %s" % [fighters]
	var before: int = fighters[0].hp
	drive.face(_toward_foe())
	drive.hold(KEY_UP, true)
	var met := _until_windup(400)
	drive.hold(KEY_UP, false)
	if not met:
		return "the creature below never wound up"
	for i in 120:
		drive.frame(TICK)
		var now: int = port.objects.combatants[0].hp
		if now < before:
			# A blow that fells cannot be told from a harder one.
			return before - now if now > 0 else "the blow below felled the traveller from %d" % before
	return "the blow below never landed"
