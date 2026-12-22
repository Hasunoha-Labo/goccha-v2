extends RefCounted
## The ground the player stands on, from the public terrain of the player's own cell.


## The world's name for that ground, or "" outside the land.
static func ground(port: RefCounted) -> String:
	var shape: Dictionary = port.terrain(Rect2i(port.snapshot.player.cell, Vector2i.ONE))
	return "" if shape.is_empty() else shape.ground_names[shape.ground[0]]
