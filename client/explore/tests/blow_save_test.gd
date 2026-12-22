extends "save_stage.gd"
## A blow saved while a key walks the traveller another way.


func _cases() -> Array:
	# The world shortens some rounded directions again, so the angle matters.
	return [_blow.bind(0.0), _blow.bind(23.0), _blow.bind(61.0)]


## The traveller turns to the opponent it strikes while a key walks it elsewhere. Loading does
## not take the held key for a new order, which would turn it away again.
func _blow(turn: float) -> String:
	await _open("blow")
	drive.face(_toward_foe())
	drive.hold(KEY_UP, true)
	for i in 240:
		if drive.view.port.query_attack(_foe().observed_id) == "":
			break
		drive.frame(TICK)
	drive.hold(KEY_UP, false)
	drive.drag(MOUSE_BUTTON_RIGHT, Vector2(turn, 0))
	drive.hold(KEY_RIGHT, true)
	drive.frame(TICK)
	if turn != 0.0 and drive.view._direction == drive.view.port.snapshot.player.move:
		return "the key's direction is exactly the world's, so this shows nothing"
	drive.tap(KEY_J)
	_play(3)
	var me: Dictionary = drive.view.port.objects.combatants[0]
	var away := Vector2(sin(me.heading), cos(me.heading)).angle_to(drive.view.port.snapshot.player.move)
	if me.phase != "windup" or absf(away) < 0.5:
		return "not striking one way and held another: %s, %f rad" % [me, away]
	var failure := await _twice(30)
	drive.hold(KEY_RIGHT, false)
	return failure
