extends "res://actor/tests/worn_clearance_samples_test.gd"
## With what both hands hold. That brings both arms across the chest, into it even on the bare body. Sleeves over a
## trunk are not measured here: they go so far into it with the arms that the count of overlaps, up to 108, no longer
## tells thin sleeves from thick ones.


func _both() -> bool:
	return true


func _looks() -> Array[String]:
	return ["", "suit_32", "suit_64", "suit_128"]


func _controls() -> Array[Callable]:
	return []
