extends RefCounted
## The game's own world with people in it who have something to say, for films and stills of a talk:
## nobody in the game speaks yet. Everything but the talks and the people put here by hand is the
## world's own answer. The words are stand-ins and belong to the pictures alone.

const WorldPort := preload("res://explore/world_port.gd")
const UNIT := GocchaExplore.UNITS_PER_TILE
## Handles no world gives.
const FIRST := 900001

var world: Object
## From how far two can talk [tiles].
var reach := 1.5
## By id: {name, at: Vector2 in tiles, call, says, replies}.
var people: Dictionary[int, Dictionary] = {}


func _init(behind: Object = null) -> void:
	world = behind if behind != null else WorldPort.new()._world


func put(name: String, at: Vector2, call: String, says: Array, replies: Array) -> int:
	var id := FIRST + people.size()
	people[id] = {"name": name, "at": at, "call": call, "says": says, "replies": replies}
	return id


func object_snapshot() -> Dictionary:
	var objects: Dictionary = world.object_snapshot()
	var tick: int = world.snapshot().tick
	objects.talks = []
	for id in people:
		objects.residents.append({"name": people[id].name, "observed_id": id, "visible": true, "look": id, "calling": "",
				"position": Vector2i((people[id].at * UNIT).round()), "velocity": Vector2.ZERO, "last_seen_tick": tick})
		objects.talks.append({"observed_id": id, "call": people[id].call})
	return objects


func query_talk(id: Variant) -> Dictionary:
	var reason := "unavailable"
	if people.has(id):
		var here := Vector2(world.snapshot().player.position) / UNIT
		reason = "" if here.distance_to(people[id].at) <= reach else "out_of_reach"
	return {"reason": reason, "says": people[id].says if reason == "" else [],
			"replies": people[id].replies if reason == "" else []}


func talk_action(_id: Variant, _reply: Variant) -> String:
	return ""


func query_trade(id: Variant) -> Dictionary:
	return {"reason": "unavailable", "money": 0, "shop_money": 0, "shop": [], "bag": []} if people.has(id) else world.query_trade(id)


func advance(usec: int) -> Array[Dictionary]:
	return world.advance(usec)


func area_size() -> Vector2i:
	return world.area_size()


func attack(id: Variant) -> String:
	return world.attack(id)


func bag_action(id: Variant, action: Variant, x: Variant, y: Variant) -> String:
	return world.bag_action(id, action, x, y)


func holds_move(direction: Vector2) -> bool:
	return world.holds_move(direction)


func exchange_action(id: Variant, item: Variant, goods: Variant) -> String:
	return world.exchange_action(id, item, goods)


func land(since: int) -> Dictionary:
	return world.land(since)


func land_at(cell: Vector2i) -> Dictionary:
	return world.land_at(cell)


func loot_action(id: Variant, item: Variant, action: Variant, x: int, y: int) -> String:
	return world.loot_action(id, item, action, x, y)


func money() -> Variant:
	return world.money() if world.has_method("money") else null


func move_to(to: Vector2i) -> String:
	return world.move_to(to)


func open_chest(id: Variant) -> String:
	return world.open_chest(id)


func pick_up(id: Variant, x: int, y: int) -> String:
	return world.pick_up(id, x, y)


func query_attack(id: Variant) -> String:
	return world.query_attack(id)


func query_carry(id: Variant) -> String:
	return world.query_carry(id)


func query_exchange(id: Variant, item: Variant, goods: Variant) -> Dictionary:
	return world.query_exchange(id, item, goods)


func query_sources() -> Array[Dictionary]:
	return world.query_sources()


func query_ground() -> Dictionary:
	return world.query_ground()


func query_loot(id: Variant) -> Dictionary:
	return world.query_loot(id)


func query_open_chest(id: Variant) -> String:
	return world.query_open_chest(id)


func query_pick_up(id: Variant) -> String:
	return world.query_pick_up(id)


func query_rescue() -> Dictionary:
	return world.query_rescue()


func rescue() -> Dictionary:
	return world.rescue()


func save_journey(path: String) -> String:
	return world.save_journey(path)


func save_journey_view(path: String, view: Dictionary) -> String:
	return world.save_journey_view(path, view)


func set_move(direction: Vector2) -> String:
	return world.set_move(direction)


func set_paused(pause: bool) -> String:
	return world.set_paused(pause)


func snapshot() -> Dictionary:
	return world.snapshot()


func stairs_snapshot() -> Dictionary:
	return world.stairs_snapshot() if world.has_method("stairs_snapshot") else {"available": false, "return_at": null, "place": "", "ways": []}


func stop() -> String:
	return world.stop()


func terrain(origin: Vector2i, size: Vector2i) -> Dictionary:
	return world.terrain(origin, size)


func trade_action(id: Variant, item: Variant, action: Variant, x: int, y: int) -> String:
	return world.trade_action(id, item, action, x, y)


func use_stairs() -> String:
	return world.use_stairs()
