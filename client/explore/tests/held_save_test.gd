extends "save_stage.gd"
## Keys held through F5 and F9: one still down means the same ground direction under the saved
## view, one let go means none. Nobody turns the camera back.
const FreeCamera := preload("res://explore/free_camera.gd")


func _cases() -> Array:
	return [_sidestep, _released]


## #120: bait the beetle's charge, walk aside under another view than the first, and save in the
## middle of the rush with the key down. Nobody turns the camera back.
func _sidestep() -> String:
	await _open("sidestep")
	drive.face(_toward_foe())
	if is_equal_approx(drive.view.camera.yaw, FreeCamera.QUARTER_YAW):
		return "the view was not turned, so this shows nothing"
	drive.hold(KEY_UP, true)
	for i in 240:
		if _toward_foe().length() <= 3.85 * GocchaExplore.UNITS_PER_TILE:
			break
		drive.frame(TICK)
	drive.hold(KEY_UP, false)
	if not _until_windup(100):
		return "no charge"
	_play(18)
	drive.hold(KEY_RIGHT, true)
	var stood: Vector2i = _foe().position
	_play(18)
	if _foe().phase != "windup" or _foe().position == stood:
		return "the beetle is not rushing: %s" % _foe()
	if drive.view.port.snapshot.player.move == Vector2.ZERO:
		return "not walking aside"
	var failure := await _twice(44)
	if failure != "":
		return failure
	drive.hold(KEY_RIGHT, false)
	var cues: Array = drive.view.port.events.map(func(e: Dictionary) -> String: return e.get("cue", ""))
	if cues.count("miss") != 1 or cues.has("hurt") or drive.view.port.objects.combatants[0].hp != 36:
		return "the sidestep did not save the traveller: %s" % [cues]
	return ""


## The key of the save is up at the load: the traveller comes to rest. Another key is down
## instead: it walks where the saved view says.
func _released() -> String:
	await _open("released")
	drive.drag(MOUSE_BUTTON_RIGHT, Vector2(-177, 31))
	drive.hold(KEY_RIGHT, true)
	_play(5)
	var failure := _save()
	var at: Vector2i = drive.view.port.snapshot.player.position
	var view: Dictionary = drive.view.camera.state()
	var rests: float = drive.view.port.coast() * GocchaExplore.UNITS_PER_TILE + 1.0
	drive.hold(KEY_RIGHT, false)
	if failure == "":
		failure = await _load()
	if failure != "":
		return failure
	if drive.view.port.snapshot.player.move != Vector2.ZERO:
		return "a released key still walks"
	_play(10)
	if Vector2(drive.view.port.snapshot.player.position - at).length() > rests or drive.view.camera.state() != view:
		return "the traveller or the view moved by itself"
	drive.hold(KEY_DOWN, true)
	failure = await _load()
	if failure != "":
		return failure
	var expected: Vector2 = drive.view.camera.ground_direction(Vector2.DOWN)
	var move: Vector2 = drive.view.port.snapshot.player.move
	drive.hold(KEY_DOWN, false)
	if move.distance_to(expected) > 0.001 or move == Vector2.ZERO:
		return "the key now down walks %s, not %s" % [move, expected]
	return ""
