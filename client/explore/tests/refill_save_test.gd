extends "save_stage.gd"
## A used-up supply keeps its slot through F5 and F9 and takes it back when the same supply is
## picked up, and only then.


func _cases() -> Array:
	return [_waits, _by_hand]


func _wear_and_use_up(names: Array) -> String:
	var failure := await _take(names)
	if failure != "":
		return failure
	drive.tap(KEY_1)
	await _settle()
	drive.tap(KEY_2)
	await _settle()
	return "" if _row(_named("鉄製の剣")).equipped and _named("砥石") == 0 else "not worn, or the stone is left"


## Nothing else takes the slot: not what is picked up next, not a frame, not the load. The stone
## does, under the new handle it has, with the first key.
func _waits() -> String:
	await _open("waits")
	var failure := await _wear_and_use_up(["鉄製の剣", "砥石"])
	if failure == "":
		failure = await _take(["鉄製の胸当て", "薬草軟膏"])
	if failure == "":
		failure = await _idle(1)
	if failure != "":
		return failure
	var vest := _named("鉄製の胸当て")
	var bound := _bound()
	if _shows(1) != ["×0", true] or bound.slice(0, 4) != [_named("鉄製の剣"), 0, vest, _named("薬草軟膏")]:
		return "the used-up stone left %s, %s" % [_shows(1), bound]
	# A key held through F9 keeps walking, and the waiting slot answers no key on the first frame.
	drive.hold(KEY_RIGHT, true)
	_play(1)
	# The driver is replaced by the load, so the key goes through whichever is current.
	failure = await _twice(5, {0: func() -> void: drive.tap(KEY_2)})
	drive.hold(KEY_RIGHT, false)
	if failure != "":
		return failure
	drive.hold(KEY_LEFT, true)
	_play(10)
	drive.hold(KEY_LEFT, false)
	if _bound() != bound or _shows(1) != ["×0", true] or _row(vest).equipped or not _row(bound[0]).equipped:
		return "after the load %s, %s" % [_shows(1), _bound()]
	failure = await _take(["砥石"])
	var stone := _named("砥石")
	if failure != "" or _bound()[1] != stone or _shows(1) != ["", true] or _bound().count(stone) != 1:
		return "the stone did not come back to 2: %s %s, %s" % [failure, _shows(1), _bound()]
	drive.tap(KEY_2)
	await _settle()
	if _named("砥石") != 0 or _shows(1)[0] != "×0":
		return "the stone on 2 was not used"
	# Unreadable and incompatible records change nothing of it.
	var slot := current_scene.get_node("JourneySave")
	var good: String = slot.path
	slot.path = good + ".bad"
	var file := FileAccess.open(slot.path, FileAccess.WRITE)
	file.store_string("bad")
	file.close()
	var scene := current_scene
	drive.tap(KEY_F9)
	drive.tap(KEY_F9)
	await _settle()
	if current_scene != scene or _shows(1)[0] != "×0":
		return "a failed load changed the slots: %s" % [_bound()]
	return ""


## Cleared by hand while it waits, it is not given back; overwritten, the new thing stays.
func _by_hand() -> String:
	await _open("hand")
	var failure := await _wear_and_use_up(["鉄製の剣", "砥石"])
	if failure != "":
		return failure
	drive.click(MOUSE_BUTTON_RIGHT, _ui().hotbar.slots[1].get_global_rect().get_center())
	await _settle()
	failure = _save()
	if failure == "":
		failure = await _load()
	if failure == "":
		failure = await _take(["砥石", "薬草軟膏"])
	if failure == "":
		failure = await _idle(1)
	if failure != "":
		return failure
	if _bound().has(_named("砥石")) or _shows(1) != ["", false] or _bound()[2] != _named("薬草軟膏"):
		return "a slot cleared by hand came back: %s" % [_bound()]
	return ""
