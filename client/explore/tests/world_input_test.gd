extends "res://explore/tests/world_order_test.gd"
## Orders held by a pause and forbidden by the fall, and the stairs and the ground. A script of
## its own, since a run ends after 120 frames. What ends an order is in order_table_test.gd.


func _cases() -> Array:
	return [_pause_holds_and_the_fall_forbids, _stairs_and_ground]
