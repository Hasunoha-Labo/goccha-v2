extends "res://explore/talk/talk_test.gd"
## The map of known land and a talk: never both at once.


func _cases() -> Array:
	return [_no_map_in_a_talk, _a_talk_puts_the_map_away]


func _no_map_in_a_talk() -> String:
	await _set_up()
	drive.view._talk(SPEAKER)
	drive.frame()
	if not _talk().active():
		return "no talk began"
	drive.tap(KEY_M)
	drive.frame()
	return "" if _talk().active() and not drive.view.chart.visible else "M in a talk: talk %s, map %s" % [_talk().active(), drive.view.chart.visible]


func _a_talk_puts_the_map_away() -> String:
	await _set_up()
	drive.tap(KEY_M)
	drive.frame()
	if not drive.view.chart.visible:
		return "M opened nothing"
	drive.view._talk(SPEAKER)
	drive.frame()
	return "" if _talk().active() and not drive.view.chart.visible else "talk %s, map %s" % [_talk().active(), drive.view.chart.visible]
