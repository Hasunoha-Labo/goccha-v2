extends "res://actor/tests/hurt_recoil.gd"


func _look() -> String:
	return "vest"


func _controls() -> Array[Callable]:
	return [_rigid_cloak_and_arms_are_caught]
