extends "res://actor/tests/creature_sidestep.gd"

const SIDESTEPPED := ["charge sidestepped", 913, 307, false, RAM_MPS]


func _checks() -> Array[Callable]:
	return [_a_sidestep_in_reach_clears_the_horn, _a_lunge_dead_ahead_is_caught]


func _places() -> Array[Array]:
	return [
		SIDESTEPPED,
		["charge swayed", 913, 192, true, RAM_MPS],
		["sidestep at the head of a charge", 529, 307, true, RAM_MPS],
	]


func _a_lunge_dead_ahead_is_caught() -> String:
	var blind := _nearest(SIDESTEPPED, false, _strides(), false)
	print("control: lunging as if it stood dead ahead, %.3f m" % blind.near)
	if blind.near > TOUCH:
		return "the measure passes a horn that lunges at a hero gone aside"
	return ""
