extends "save_stage.gd"
## The record after the traveller has fallen.


func _cases() -> Array:
	return [_fallen]


## Once the traveller has fallen, nothing is written over the record and the arrangement cannot be
## used. Loading brings back the view, the slots kept empty and the blade they put in the hand.
func _fallen() -> String:
	await _open("fallen")
	var failure := await _take(["鉄製の剣", "鉄製の胸当て"])
	if failure != "":
		return failure
	var sword := _named("鉄製の剣")
	var vest := _named("鉄製の胸当て")
	drive.click(MOUSE_BUTTON_RIGHT, _ui().hotbar.slots[_bound().find(vest)].get_global_rect().get_center())
	drive.drag(MOUSE_BUTTON_RIGHT, Vector2(-41, 12))
	await _settle()
	failure = _save()
	if failure != "":
		return failure
	var bytes := FileAccess.get_file_as_bytes(current_scene.get_node("JourneySave").path)
	var saved := [_seen(), drive.view.camera.state(), _bound(), _off()]
	if not _off().has(vest) or _bound().count(0) != 9:
		return "not one slot emptied by hand: %s" % [saved.slice(2)]
	drive.face(_toward_foe())
	drive.hold(KEY_UP, true)
	if not _until_windup(240):
		return "no opponent"
	drive.hold(KEY_UP, false)
	for i in 2000:
		drive.frame(TICK)
		if drive.view.port.objects.combatants[0].phase == "fallen":
			break
	await _settle()
	drive.tap(KEY_1 + _bound().find(sword))
	drive.tap(KEY_F5)
	drive.tap(KEY_F5)
	if drive.view.port.objects.combatants[0].hp != 0 or _row(sword).equipped:
		return "the traveller is not down, or wears the sword all the same"
	if FileAccess.get_file_as_bytes(current_scene.get_node("JourneySave").path) != bytes:
		return "the record changed after the fall"
	failure = await _load()
	if failure != "":
		return failure
	if [_seen(), drive.view.camera.state(), _bound(), _off()] != saved:
		return "not the moment before the fall: %s" % [[drive.view.camera.state(), _bound(), _off()]]
	drive.tap(KEY_1 + _bound().find(sword))
	await _settle()
	return "" if _row(sword).equipped and not _bound().has(vest) else "the slots do not work after the load: %s" % [_bound()]
