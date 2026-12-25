extends "res://explore/tests/scripted_world.gd"
## The scripted world with trees on open grass, and with opponents, people, chests, sacks and
## carts as rows of the object snapshot.

var rows: Array[Dictionary] = []
var people: Array[Dictionary] = []
var chests: Array[Dictionary] = []
var sacks: Array[Dictionary] = []
var carts: Array[Dictionary] = []


static func grown(trees: Array[Vector2i], at: Vector2, size := Vector2i(32, 32)) -> RefCounted:
	var cells := meadow(size)
	for cell in trees:
		cells[cell].feature = "tree"
	return load("res://explore/tests/wood_world.gd").new(cells, at)


## Puts a thing that stands free on this cell: a rock is of the ground, all else a feature on it.
func stand(cell: Vector2i, kind: String) -> void:
	truth[cell]["ground" if kind == "rock" else "feature"] = kind


func object_snapshot() -> Dictionary:
	var objects := super.object_snapshot()
	objects.combatants = rows.duplicate(true)
	objects.residents = people.duplicate(true)
	objects.chests = chests.duplicate(true)
	objects.sacks = sacks.duplicate(true)
	objects.carts = carts.duplicate(true)
	return objects
