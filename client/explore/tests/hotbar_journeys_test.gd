extends "save_stage.gd"
## Quick slots that name what is gone or belongs to another journey.

## The journey of the first case, for the second to tell apart.
var _first := {}


func _cases() -> Array:
	return [_spent, _separate]


## The last of a supply is used and saved within one frame: its slot waits for the next one after
## the load, as it does without one.
func _spent() -> String:
	await _open("spent")
	await _take_all()
	var stone := _named("砥石")
	var at := _bound().find(stone)
	var sword := _named("鉄製の剣")
	drive.tap(KEY_1 + _bound().find(sword))
	await _settle()
	var left: int = _row(stone).count
	for i in left:
		drive.tap(KEY_1 + at)
		if i < left - 1:
			await _settle()
	if not _row(stone).is_empty() or _bound()[at] != stone:
		return "the stone was not used up this very frame: %s" % [_row(stone)]
	var failure := _save()
	if failure != "":
		return failure
	await _settle()
	var after := _bound()
	if after[at] != 0 or _shows(at) != ["×0", true]:
		return "after the last use %s, %s" % [_shows(at), after]
	failure = await _load()
	if failure != "":
		return failure
	if _bound() != after or _shows(at) != ["×0", true]:
		return "after the last use %s, loaded %s" % [after, _bound()]
	_first = {"path": current_scene.get_node("JourneySave").path, "slots": after,
			"saved": drive.view.view_state().hotbar.slots}
	return ""


## A second journey has slots of its own, one supply in the first. A write that fails leaves them
## and the record alone.
func _separate() -> String:
	await _open("other")
	if _bound().count(0) != 10 or not _ui().hotbar._removed.is_empty():
		return "a new game starts with slots of the last one: %s" % [_bound()]
	var failure := await _take(["鉄製の槍"])
	if failure != "":
		return failure
	var one := _bound()
	if one.count(0) != 9 or one == _first.slots:
		return "expected one slot of its own: %s" % [one]
	failure = _save()
	if failure != "":
		return failure
	var slot := current_scene.get_node("JourneySave")
	var other: String = slot.path
	var bytes := FileAccess.get_file_as_bytes(other)
	slot.path = other.path_join("missing")
	drive.tap(KEY_F5)
	if not slot.notice.text.contains("保存できません") or _bound() != one or FileAccess.get_file_as_bytes(other) != bytes:
		return "a failed write left %s" % [_bound()]
	# Slots of the one journey in the world of the other are not written.
	slot.path = other
	var mixed: Dictionary = drive.view.view_state()
	mixed.hotbar.slots = _first.saved
	if drive.view.port.save_journey(other, mixed) != "save_failed" or FileAccess.get_file_as_bytes(other) != bytes:
		return "the slots of another journey were written"
	for turn: Array in [[_first.path, _first.slots], [other, one]]:
		current_scene.get_node("JourneySave").path = turn[0]
		failure = await _load()
		if failure != "":
			return failure
		if _bound() != turn[1]:
			return "%s came back with %s" % [turn[0].get_file(), _bound()]
	return ""
