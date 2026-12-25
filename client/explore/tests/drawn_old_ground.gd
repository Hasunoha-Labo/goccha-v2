extends RefCounted
## What the view draws of the old ground against what the world reports now.


## Each reported bank by where it runs: its kind and how much of it is left at either end.
static func reported(port: RefCounted) -> Dictionary:
	var ground: Dictionary = port.old_ground()
	var found := {}
	for i in ground.get("kinds", PackedByteArray()).size():
		var a: Vector2 = ground.ends[2 * i]
		var b: Vector2 = ground.ends[2 * i + 1]
		found[Vector4(a.x, a.y, b.x, b.y)] = [ground.kind_names[ground.kinds[i]], Vector2(ground.left[2 * i], ground.left[2 * i + 1]) / 100.0]
	return found


## "" when it throws shadows and draws nothing itself, of the banks in sight and of no other but
## those that are scattering.
static func check(view: Node3D) -> String:
	var drawn: Node3D = view.old_ground
	if drawn.cast_shadow != GeometryInstance3D.SHADOW_CASTING_SETTING_SHADOWS_ONLY:
		return "the banks themselves are drawn"
	var in_sight: Array = drawn.banks.keys().filter(func(key: Vector4) -> bool: return drawn.banks[key].in_sight)
	var now := reported(view.port)
	if in_sight.size() != now.size() or not now.has_all(in_sight):
		return "%d banks are drawn as in sight, the world reports %d" % [in_sight.size(), now.size()]
	return "" if drawn.visible != drawn.banks.is_empty() else "%d banks, shown: %s" % [drawn.banks.size(), drawn.visible]
