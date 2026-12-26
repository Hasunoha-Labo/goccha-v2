extends "res://actor/tests/worn_clearance.gd"


func _controls() -> Array[Callable]:
	return [_unfitted_arms_are_caught, _weapon_through_the_chest_is_caught]
