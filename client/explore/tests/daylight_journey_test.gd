extends "res://explore/tests/daylight_test.gd"
## Start close to sunset to save ten hours of idle simulation. The same journey
## runs through both saves, the stairs, midnight and the pause at dawn.


func _cases() -> Array:
	return [_from_afternoon, _midnight, _pause_holds_it]


func _from_afternoon() -> String:
	JourneyStart.at(saves, 17, 30)
	began = 17 * 60 + 30
	var failure := _start()
	if failure != "":
		return failure
	return await _journey()
