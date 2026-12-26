extends "res://actor/tests/creature_figure_test.gd"
## Hit/miss horn-to-hero reach checks split from creature_figure_test.gd so each script stays
## well within the 60 s local / 120 s CI budget.


func _checks() -> Array[Callable]:
	return [
		_every_hit_touches_the_hero,
		_no_miss_touches_the_hero,
		_a_miss_clears_the_hero_as_drawn,
		_a_side_on_hit_is_not_run_through,
	]
