extends "res://actor/tests/sounds_test.gd"


func _checks() -> Array[Callable]:
	return [
		_distant_sounds_come_and_go.bind(false, MIDNIGHT, "amb_gust", Vector2(16.0, 38.0), false),
	]
