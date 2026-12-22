extends "res://explore/tests/world_loot_test.gd"
## What closes the body's window, and what the body holds when it is opened again, on the same
## scripted world. A script of its own, since a run ends after 120 frames.


func _cases() -> Array:
	return [_closed_by_turning_away, _left_and_opened_again]
