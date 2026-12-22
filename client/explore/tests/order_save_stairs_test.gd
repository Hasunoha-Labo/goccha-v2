extends "res://explore/tests/order_save_test.gd"
## Saving on the way to the stairs, as order_save_test.gd does for the other orders: once the
## beetle has fallen, from the road before the entrance.


func _cases() -> Array:
	return [_the_stairs_on_the_way]


func _the_stairs_on_the_way() -> String:
	var body: Variant = await _beside_the_body("stairs")
	if body is String:
		return body
	var marker: Vector3 = drive.view.port.landmark_point()
	var failure := drive.walk_to(Vector2(drive.here().x, marker.z + 4.0), func() -> String: return "")
	if failure != "":
		return failure
	for on_the_way: int in [5, 0]:
		if drive.view.port.stairs.available:
			return "the stairs are at hand before the order"
		failure = await _saved_with(func() -> String: return await _choose_on(_stairs(), "迷宮へ下りる"), on_the_way, "use_stairs")
		if failure != "":
			return "the stairs, saved %d ticks on: %s" % [on_the_way, failure]
	if drive.view.port.stairs.return_at != null:
		return "went down all the same"
	# Ordered after the save, the stairs are taken, and the record is still above ground.
	for later: int in [1, 0]:
		failure = await _ordered_after_saving(func() -> String: return await _choose_on(_stairs(), "迷宮へ下りる"), later,
				func() -> bool: return drive.view.port.stairs.return_at != null)
		if failure != "":
			return "the stairs %d ticks after the save: %s" % [later, failure]
	return "" if drive.view.port.stairs.return_at == null else "the record is below ground"


## A pixel that shows the entrance.
func _stairs() -> Vector2:
	var port: RefCounted = drive.view.port
	for entity: Dictionary in port.snapshot.entities:
		if entity.kind != "dungeon_entrance":
			continue
		var centre: Vector2 = drive.view.camera.unproject_position(drive.view.pointer.on_ground(port.point(entity.position, 0)))
		for ring in range(0, 120, 4):
			for step in 16:
				var at := centre + Vector2.from_angle(step * TAU / 16) * ring
				if not root.get_visible_rect().has_point(at):
					continue
				_motion(at)
				if root.gui_get_hovered_control() == null and drive.view.pointer.at(at).get("kind") == Pointer.STAIRS:
					return at
	return Vector2.INF
