extends "floor_save_test.gd"
## A chest of the game's own crypt through the real world: G opens it, what the bridge tells of it before
## and after that, and that a journey saved while its lid goes up comes back with it open and
## at rest, once opened for good.

const CryptByStart := preload("res://explore/tests/crypt_by_start.gd")
const KEYS := ["blocks", "heading", "last_seen_tick", "observed_id", "opened", "position", "visible"]


func _cases() -> Array:
	return [_a_chest_below]


func _a_chest_below() -> String:
	await _open("chest")
	var failure := _reach_the_stairs()
	if failure != "":
		return failure
	_use_stairs()
	var port: RefCounted = drive.view.port
	if port.stairs.return_at == null or not port.objects.chests.is_empty():
		return "on arrival below: %s" % [port.objects.chests]
	# The wooden chest stands in a room on the middle floor.
	for way: Array in [CryptByStart.DOWN[0], CryptByStart.DOWN[1].slice(0, 4) + CryptByStart.TO_THE_CHEST]:
		if way != CryptByStart.DOWN[0]:
			_use_stairs()
			port = drive.view.port
		failure = CryptByStart.go(port, way, drive.frame.bind(8 * TICK))
		if failure != "":
			return failure
	var wooden: Array = port.objects.chests.filter(func(c: Dictionary) -> bool: return c.blocks)
	if wooden.size() != 1:
		return "in the room with the chest: %s" % [port.objects.chests]
	var row: Dictionary = wooden[0]
	var id: int = row.observed_id
	var keys := row.keys()
	keys.sort()
	if keys != KEYS or row.opened or not row.visible or port.query_loot(id) != {"reason": "out_of_reach", "items": [], "take_all_blocked": ""} \
			or port.query_open_chest(id) != "out_of_reach":
		return "a shut chest across the room: %s, %s, %s" % [row, port.query_loot(id), port.query_open_chest(id)]
	var offered: Array[Dictionary] = [{"observed_id": id, "position": row.position, "opened": false, "heading": row.heading}]
	if port.query_sources() != offered or drive.view.pickup.marked() != id or not drive.view.holder_ring.visible:
		return "G means %d of %s" % [drive.view.pickup.marked(), port.query_sources()]
	drive.tap(KEY_G)
	while port.query_open_chest(id) == "out_of_reach" and drive.view.orders.active():
		drive.frame()
	if port.query_loot(id) != {"reason": "closed", "items": [], "take_all_blocked": ""} or port.loot_action(id, 0, "take_all") == "":
		return "beside the shut chest: %s" % [port.query_loot(id)]
	for i in 200:
		drive.frame()
		if drive.view.chests.raised(id) > 0.0:
			break
	var lid: float = drive.view.chests.raised(id)
	if not port.chest(id).opened or lid <= 0.0 or lid >= 0.95 or drive.view.loot.visible:
		return "the lid at %s, opened %s, the window %s" % [lid, port.chest(id).opened, drive.view.loot.visible]
	var inside: Dictionary = port.query_loot(id)
	if inside.reason != "" or inside.items.size() != 2:
		return "the open chest holds %s" % [inside]
	failure = _save()
	if failure == "":
		failure = await _load()
	if failure != "":
		return failure
	port = drive.view.port
	if absf(drive.view.chests.raised(id) - 1.0) > 0.001 or not port.chest(id).opened or port.query_loot(id) != inside:
		return "resumed with the lid at %s and %s inside" % [drive.view.chests.raised(id), port.query_loot(id)]
	for i in 40:
		drive.frame()
	if drive.view.loot.visible or drive.view.player.observe().clip == "Interact_Reach" or drive.view.sounds._world_voice.stream != null:
		return "the opening went on after the journey was resumed"
	if port.query_open_chest(id) != "unavailable" or port.loot_action(id, 0, "take_all") != "" or not port.query_loot(id).items.is_empty():
		return "after it: %s, %s" % [port.query_open_chest(id), port.query_loot(id)]
	drive.frame()
	return "" if port.chest(id).opened and drive.view.chests.shown(id) != null else "the emptied chest is gone"
