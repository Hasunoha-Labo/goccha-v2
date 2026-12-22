extends "res://explore/tests/struck_test.gd"


func _cases() -> Array:
	return [_slow, _paused_then_loaded]
