extends "res://explore/tests/scripted_world.gd"
## The scripted world with trees on open grass, and with opponents, chests and sacks as rows of
## the object snapshot.

var rows: Array[Dictionary] = []
var chests: Array[Dictionary] = []
var sacks: Array[Dictionary] = []


static func grown(trees: Array[Vector2i], at: Vector2, size := Vector2i(32, 32)) -> RefCounted:
	var cells := meadow(size)
	for cell in trees:
		cells[cell].feature = "tree"
	return load("res://explore/tests/wood_world.gd").new(cells, at)


func object_snapshot() -> Dictionary:
	var objects := super.object_snapshot()
	objects.combatants = rows.duplicate(true)
	objects.chests = chests.duplicate(true)
	objects.sacks = sacks.duplicate(true)
	return objects
