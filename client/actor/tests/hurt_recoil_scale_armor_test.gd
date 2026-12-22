extends "res://actor/tests/hurt_recoil.gd"


func _look() -> String:
	return "scale_armor"


func _controls() -> Array[Callable]:
	return [
		_unpressed_cloak_is_caught,
		_wrong_timing_is_caught,
		_old_pose_is_caught,
	]
