extends "res://explore/loot/loot_journey.gd"
## What the screen still means to do when the journey is saved. A walk to a place is the world's
## own: it is in the record and goes on, in the journey that goes on and in the one loaded
## alike. A blow asked for by a click while a key still walks toward the creature waits on the
## screen for its reach; a record does not hold it, so the save ends it and both journeys walk
## on without it.


func _cases() -> Array:
	return [_a_walk_to_a_place_goes_on, _a_blow_waiting_for_reach_ends_with_the_save]


func _a_walk_to_a_place_goes_on() -> String:
	await _open("walk")
	var port: RefCounted = drive.view.port
	var from: Vector2i = port.snapshot.player.position
	var at := _open_ground()
	if not at.is_finite():
		return "no open ground to click"
	drive.click(MOUSE_BUTTON_LEFT, at)
	for i in 5:
		drive.frame(TICK)
	var goal: Variant = port.snapshot.player.destination
	if goal == null or drive.view.orders.active() or port.snapshot.player.position == from:
		return "the click on the ground began no walk of the world's: toward %s" % [goal]
	var failure := await _twice(40)
	if failure != "":
		return failure
	port = drive.view.port
	var reached: Vector2i = port.snapshot.player.position
	return "" if Vector2(reached - goal).length() < Vector2(from - goal).length() - 1.0 \
			else "the saved walk did not go on toward %s: from %s to %s" % [goal, from, reached]


func _a_blow_waiting_for_reach_ends_with_the_save() -> String:
	await _open("blow")
	var failure := await _take(["鉄製の剣"])
	if failure != "":
		return failure
	drive.tap(KEY_1)
	await _settle()
	drive.face(_toward_foe())
	failure = _save()
	if failure != "":
		return failure
	# How many ticks of walking bring the beetle into reach, from this record.
	var ticks := _walk_until_reach(600)
	if ticks < 0:
		return "the beetle never came into reach"
	var lead := maxi(int(0.25 / TICK), 2)
	if ticks <= lead:
		return "the beetle is in reach after %d ticks, too soon to ask before it" % ticks
	failure = await _load()
	if failure != "":
		return failure
	# The same walk, and the click a quarter of a second before the reach.
	_walk_until_reach(ticks - lead)
	var port: RefCounted = drive.view.port
	var foe: int = _foe().observed_id
	var at := _pixel(Pointer.FOE, foe)
	if not at.is_finite() or port.query_attack(foe) != "out_of_reach":
		return "%d ticks before the reach the beetle says '%s'" % [lead, port.query_attack(foe)]
	var asked: int = port.issued.size()
	drive.hold(KEY_UP, true)
	drive.click(MOUSE_BUTTON_LEFT, at)
	if drive.view._attack_target != foe or drive.view.orders.active():
		return "the click with the key held asked for no waiting blow: %s" % [port.issued.slice(asked)]
	failure = await _twice(lead + 30)
	drive.hold(KEY_UP, false)
	if failure != "":
		return "saved with the blow waiting: %s" % failure
	port = drive.view.port
	if port.issued.any(func(entry: Array) -> bool: return entry[0] == "attack") or drive.view._attack_target != 0:
		return "the loaded journey struck: %s" % [port.issued]
	return "" if port.query_attack(_foe().observed_id) != "out_of_reach" else "the walk never brought the beetle into reach"


## Walks toward the beetle by key until it is in reach, at most `limit` ticks: how many ticks
## that took, or -1. The key is let go at the end.
func _walk_until_reach(limit: int) -> int:
	var port: RefCounted = drive.view.port
	drive.hold(KEY_UP, true)
	var took := -1
	for i in limit:
		drive.frame(TICK)
		if port.query_attack(_foe().observed_id) == "":
			took = i + 1
			break
	drive.hold(KEY_UP, false)
	return took


## A pixel of open ground some way from the traveller.
func _open_ground() -> Vector2:
	var centre := root.get_visible_rect().get_center()
	for ring: int in [200, 160, 240]:
		for step in 12:
			var at := centre + Vector2.from_angle(step * TAU / 12) * ring
			_motion(at)
			if root.gui_get_hovered_control() == null and drive.view.pointer.at(at).get("kind") == Pointer.GROUND:
				return at
	return Vector2.INF
