extends "res://explore/tests/world_target_test.gd"
## A walk the world gives up, on the same scripted world, told apart from arriving and from
## letting go of a key. A script of its own, since a run ends after 120 frames.


func _cases() -> Array:
	return [_a_given_up_walk_is_marked]


## A walk the world gives up, here at a living body in the way, is marked where it stopped: the
## ring breaks and draws together once at the feet. Arriving and letting go of a key show
## nothing of it, no words are added, and the next click is taken at once. What the walk was for
## is not done after it.
func _a_given_up_walk_is_marked() -> String:
	await _open(func() -> void:
		field.blocker = Vector2(16.5, 18.2)
		field.things = {HERB: _thing("薬草", Vector2(16.4, 16.6))})
	var told: String = drive.view._status.text
	drive.click(MOUSE_BUTTON_LEFT, _pixel(Vector2(16.6, 17.0), Pointer.GROUND))
	if not _until(func() -> bool: return not field.stopped.is_empty()):
		return "the walk was not stopped"
	drive.frame(0.0)
	var feet: Vector2 = drive.view.camera.unproject_position(drive.view.pointer.on_ground(drive.view.port.player_point()))
	if not drive.view._stop.visible or drive.view._stop.position.distance_to(feet) > 2.0 or drive.view._mark.visible:
		return "the stop shows %s at %s, the feet at %s, the goal mark %s" % [drive.view._stop.visible, drive.view._stop.position, feet, drive.view._mark.visible]
	if drive.view._status.text != told:
		return "words were added: '%s'" % drive.view._status.text
	await _still("walk_given_up")
	# It draws together once and is gone; it never comes back on its own.
	var left := []
	for i in 30:
		drive.frame()
		left.append(drive.view._stop_left)
	if drive.view._stop.visible or left.back() != 0.0:
		return "the stop mark lasted %s" % [left]
	for i in left.size() - 1:
		if left[i + 1] > left[i]:
			return "the stop mark came back: %s" % [left]
	# A sideways click straight after is taken, and the mark goes.
	await _open(func() -> void: field.blocker = Vector2(16.5, 18.2))
	drive.click(MOUSE_BUTTON_LEFT, _pixel(Vector2(16.6, 17.0), Pointer.GROUND))
	_until(func() -> bool: return not field.stopped.is_empty())
	drive.frame(0.0)
	field.log.clear()
	drive.click(MOUSE_BUTTON_LEFT, _pixel(Vector2(18.5, 19.0), Pointer.GROUND))
	if _sent("move_to").size() != 1 or drive.view._stop.visible:
		return "the next click after the stop: sent %s, mark %s" % [field.log, drive.view._stop.visible]
	if not _until(func() -> bool: return drive.view.port.snapshot.player.destination == null) or drive.view._stop.visible:
		return "arriving showed the stop mark"
	# Letting go of a key shows nothing either.
	drive.hold(KEY_DOWN, true)
	for i in 5:
		drive.frame()
	drive.hold(KEY_DOWN, false)
	drive.frame()
	if drive.view._stop.visible:
		return "letting go of a key showed the stop mark"
	# The herb beyond the body is not taken when the walk to it is given up.
	await _open(func() -> void:
		field.blocker = Vector2(16.5, 18.2)
		field.things = {HERB: _thing("薬草", Vector2(16.4, 16.6))})
	drive.click(MOUSE_BUTTON_LEFT, _pixel(Vector2(16.4, 16.6), Pointer.ITEM, HERB))
	if not _until(func() -> bool: return not field.stopped.is_empty()):
		return "the walk to the herb was not stopped"
	for i in 60:
		drive.frame()
	if not _sent("pick_up").is_empty() or drive.view.orders.active() or _sent("move_to").size() != 1:
		return "after the stop the herb order sent %s" % [field.log]
	# A scene opened anew remembers no stop.
	await _open(func() -> void: pass)
	drive.frame()
	return "" if not drive.view._stop.visible else "a new scene shows an old stop"
