extends "res://explore/tests/scripted_world.gd"
## The scripted world below ground: it says what kind of place it is and where the stair leads
## up, and its terrain holds only what has been seen, as the bridge's does.

const UNIT := GocchaExplore.UNITS_PER_TILE

var place := "crypt"
var stair := Vector2(3.5, 3.5)
## Opponents, as rows of the object snapshot.
var rows: Array[Dictionary] = []
var people: Array[Dictionary] = []
var items: Array[Dictionary] = []
var chests: Array[Dictionary] = []
var sacks: Array[Dictionary] = []
## What stays, as {piece, cell, facing}. Each is found with its own cell.
var things: Array[Dictionary] = []
var _found: Array[Dictionary] = []


## Solid rock of `size` with `rooms` of stone floor in it, the player at `at`.
static func dug(size: Vector2i, rooms: Array[Rect2i], at: Vector2, kind := "crypt") -> RefCounted:
	var cells := {}
	for x in size.x:
		for y in size.y:
			var inside := rooms.any(func(room: Rect2i) -> bool: return room.has_point(Vector2i(x, y)))
			cells[Vector2i(x, y)] = {"ground": "stone" if inside else "rock", "feature": "", "corners": Vector4i.ZERO}
	var made: RefCounted = load("res://explore/tests/below_world.gd").new(cells, at)
	made.place = kind
	made.stair = Vector2(rooms[0].position) + Vector2(0.5, 0.5)
	return made


## A hall with a pillar, a niche and a way out.
static func hall(kind: String) -> RefCounted:
	var made := dug(Vector2i(32, 32), [Rect2i(12, 12, 8, 7), Rect2i(15, 9, 2, 3), Rect2i(20, 14, 6, 1)], Vector2(18.5, 13.5), kind)
	made.truth[Vector2i(17, 14)].ground = "rock"
	return made


func stairs_snapshot() -> Dictionary:
	var at := Vector2i(stair * UNIT)
	return {"available": false, "return_at": at, "place": place, "ways": [{"at": at, "leads": "up", "outside": true}]}


func things_after(last: int) -> Array:
	for thing in things:
		if _known.has(thing.cell) and not _found.any(func(one: Dictionary) -> bool: return one.cell == thing.cell and one.piece == thing.piece):
			_found.append(thing.merged({"observed_id": _found.size() + 1}))
	return _found.slice(last)


func query_pick_up(_id: int) -> String:
	return "out_of_reach"


func object_snapshot() -> Dictionary:
	var objects := super.object_snapshot()
	objects.combatants = rows.duplicate(true)
	objects.residents = people.duplicate(true)
	objects.items = items.duplicate(true)
	objects.chests = chests.duplicate(true)
	objects.sacks = sacks.duplicate(true)
	return objects


func terrain(origin: Vector2i, size: Vector2i) -> Dictionary:
	var data := super.terrain(origin, size)
	if data.is_empty():
		return data
	data.ground_names.append("unknown")
	for i in data.ground.size():
		if not _known.has(data.origin + Vector2i(i % data.size.x, i / data.size.x)):
			data.ground[i] = data.ground_names.size() - 1
			data.natural[i] = 0
	return data
