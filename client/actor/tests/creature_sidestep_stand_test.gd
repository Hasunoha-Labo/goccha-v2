extends "res://actor/tests/creature_sidestep.gd"


func _places() -> Array[Array]:
	return [
		["sidestep", 776, 336, false, 0.0],
		["sway", 776, 167, true, 0.0],
		["sidestep at the head", 473, 268, true, 0.0],
	]
