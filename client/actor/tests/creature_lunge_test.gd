extends "res://actor/tests/creature_figure_test.gd"
## Lunge foot-planting, blocked-charge and cut-short-lunge checks split from creature_figure_test.gd
## so each script stays well within the 60 s local / 120 s CI budget.


func _checks() -> Array[Callable]:
	return [
		_lunging_feet_stay_planted,
		_blocked_charge_lunges_only_at_what_it_hits,
		_cut_short_lunge_steps_home,
	]
