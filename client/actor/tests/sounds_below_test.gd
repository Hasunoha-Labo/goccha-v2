extends "res://actor/tests/sounds_test.gd"


func _checks() -> Array[Callable]:
	return [
		_distant_sounds_come_and_go.bind(true, NOON, "amb_drip", Vector2(4.0, 14.0), true),
		_a_distant_sound_leaves_with_its_place,
	]
