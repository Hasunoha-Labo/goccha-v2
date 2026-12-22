extends "res://explore/tests/world_loot_test.gd"
## The body's window beside and over the open folio, and searching while paused, on the same
## scripted world. A script of its own, since a run ends after 120 frames.


func _cases() -> Array:
	return [_one_owner_beside_the_folio, _one_owner_over_the_folio, _paused_and_empty]
