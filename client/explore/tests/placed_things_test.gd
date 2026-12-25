extends SceneTree
## What stays where somebody put it, as the view shows it below ground: from the moment it is found
## and never before, in place of the wall it is set into, and alike pieces drawn together.

const Driver := preload("res://explore/tests/driver.gd")
const Below := preload("res://explore/tests/below_world.gd")
const Cases := preload("res://explore/tests/case_runner.gd")
const Furniture := preload("res://furniture/furniture.gd")
const Cracks := preload("res://explore/cave/cave_cracks.gd")
const AREA := Vector2i(32, 32)
const NORTH := Vector2i(0, 1)
## A hall, and a room behind rock that nobody has looked into.
const HALL := Rect2i(6, 14, 16, 3)
const APART := Rect2i(24, 24, 4, 4)
const START := Vector2(13.5, 15.5)

var drive: Driver


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	await Cases.run(self, [_a_shelf_stands_in_place_of_its_wall, _no_crack_runs_over_a_shelf, _a_heap_is_a_few_meshes,
			_what_is_not_found_shows_nowhere, _what_is_found_later_is_drawn_then,
			_an_item_lies_on_top_of_what_it_is_over], _close,
			func(count: int) -> String: return "placed things: %d cases" % count)


func _close() -> void:
	if drive != null:
		await drive.dispose()
		drive = null


func _open(things: Array[Dictionary], cracked: Array[Vector2i] = [], at := START) -> Below:
	await _close()
	var world: Below = Below.dug(AREA, [HALL, APART], at)
	world.things = things
	for cell in cracked:
		world.truth[cell].cracked = true
	drive = Driver.new(self, world)
	for i in 5:
		drive.frame()
	return world


static func _thing(piece: String, cell: Vector2i, facing := NORTH) -> Dictionary:
	return {"piece": piece, "cell": cell, "facing": facing}


## The walls' own bodies, as the cells they are drawn over, with the cracks on each.
func _walls() -> Dictionary[Vector2i, bool]:
	var found: Dictionary[Vector2i, bool] = {}
	for node: MeshInstance3D in drive.view.terrain.find_children("Walls", "MeshInstance3D", true, false):
		var arrays: Array = node.mesh.surface_get_arrays(0)
		for i: int in arrays[Mesh.ARRAY_TEX_UV].size():
			var cell := Vector2i(arrays[Mesh.ARRAY_TEX_UV][i])
			found[cell] = found.get(cell, false) or arrays[Mesh.ARRAY_CUSTOM0][i * 4] > 0.0
	return found


## Everything drawn many times over, by the name of its node. The dummy renderer keeps no places.
func _batches(inside: Node = drive.view.terrain) -> Array[String]:
	var found: Array[String] = []
	for node: MultiMeshInstance3D in inside.find_children("*", "MultiMeshInstance3D", true, false):
		for i in node.multimesh.instance_count:
			found.append(node.name)
	return found


func _a_shelf_stands_in_place_of_its_wall() -> String:
	for side: Array in [[Vector2i(10, 14), Vector2i(0, 1)], [Vector2i(10, 16), Vector2i(0, -1)], [Vector2i(6, 15), Vector2i(1, 0)], [Vector2i(21, 15), Vector2i(-1, 0)]]:
		var before: Vector2i = side[0]
		var behind := before - (side[1] as Vector2i)
		await _open([_thing("town_shelf", before, side[1])], [], Vector2(before) + Vector2(0.5, 0.5))
		var walls := _walls()
		if walls.has(behind) or not walls.has(behind + Vector2i(side[1].y, side[1].x)):
			return "the wall in %s is drawn as well as the shelf, or the one beside it is not" % behind
		var drawn := _batches()
		if drawn.size() != 3:
			return "a shelf is drawn as %s, not once in each pass of a wall" % [drawn]
		var place: Transform3D = drive.view.terrain.cave.walls.stand(behind, 0.0)
		if not place.origin.is_equal_approx(Vector3(behind.x + 0.5, 0.0, behind.y + 0.5)):
			return "it stands at %s, not in %s" % [place.origin, behind]
		if not place.basis.z.is_equal_approx(Vector3(side[1].x, 0.0, side[1].y)):
			return "its front looks towards %s, not %s" % [place.basis.z, side[1]]
	return ""


func _no_crack_runs_over_a_shelf() -> String:
	var weak: Array[Vector2i] = []
	for x in range(6, 22):
		weak.append(Vector2i(x, 13))
	await _open([_thing("elder_shelf", Vector2i(12, 14)), _thing("elder_shelf", Vector2i(16, 14))], weak)
	var walls := _walls()
	if walls.has(Vector2i(12, 13)) or walls.has(Vector2i(16, 13)):
		return "a shelf has the wall about it"
	if not walls.values().has(true):
		return "no wall has a crack, which proves nothing"
	for start: Vector3i in drive.view.terrain.cave.walls.cracks._starts:
		var crack: Dictionary = drive.view.terrain.cave.walls.cracks._starts[start]
		for off in range(-crack.left, crack.right + 1):
			var over := Cracks._beside(start, off)
			if over.y == 13 and over.x in [12, 16]:
				return "the crack from %s runs over the shelf in %s" % [start, over]
	return ""


func _a_heap_is_a_few_meshes() -> String:
	await _open([_thing("skull_heap", Vector2i(10, 14)), _thing("skull_heap", Vector2i(12, 14))])
	var own := Furniture.loose("skull_heap")
	var nodes: Array = drive.view.terrain.find_children("*", "MultiMeshInstance3D", true, false)
	var kinds := {}
	for one in own:
		kinds[one.id] = true
	if nodes.size() != kinds.size() + 1:
		return "two heaps are %d batches, not %d" % [nodes.size(), kinds.size() + 1]
	if _batches().size() != 2 * (own.size() + 1):
		return "two heaps are %d things, not %d" % [_batches().size(), 2 * (own.size() + 1)]
	return ""


## Two worlds that differ in one thing nobody has seen look the same.
func _what_is_not_found_shows_nowhere() -> String:
	var told: Array = []
	for with_more: bool in [false, true]:
		var things: Array[Dictionary] = [_thing("town_shelf", Vector2i(12, 14))]
		if with_more:
			things.append_array([_thing("mushroom_patch", Vector2i(25, 25)), _thing("elder_shelf", Vector2i(26, 24))])
		await _open(things)
		told.append([_batches(), _walls(), drive.view.find_children("*", "OmniLight3D", true, false).size()])
	return "" if told[0] == told[1] else "what was not found shows: %s" % [told]


func _what_is_found_later_is_drawn_then() -> String:
	var world := await _open([_thing("mushroom_patch", Vector2i(25, 25)), _thing("elder_shelf", Vector2i(26, 24))])
	if not _batches().is_empty():
		return "drawn before it was found"
	world.warp(Vector2(26.5, 26.5))
	for i in 3:
		drive.frame()
	var placed: Node3D = drive.view.terrain.placed
	if _batches(placed).size() != 1 or placed.find_children("*", "OmniLight3D", true, false).size() != 1:
		return "of the mushrooms %s are drawn" % [_batches(placed)]
	if _batches().size() != 4 or _walls().has(Vector2i(26, 23)):
		return "of the shelf %s are drawn" % [_batches()]
	return ""


## However the thing under it is turned; also what stands on that thing, and what is only remembered.
## Beside it the ground carries all.
func _an_item_lies_on_top_of_what_it_is_over() -> String:
	var ledge: float = Furniture.row("tomb_ledge").tops[0].height
	var dish: float = Furniture.row("clay_dish").tops[0].height
	var own := Vector2i(13, 15)
	for facing: Vector2i in [Vector2i(0, 1), Vector2i(1, 0), Vector2i(0, -1), Vector2i(-1, 0)]:
		# Its second cell, to the right of its front.
		var beside := own + Vector2i(facing.y, -facing.x)
		var world := await _open([_thing("tomb_ledge", own, facing), _thing("clay_dish", beside, facing)], [], Vector2(10.5, 15.5))
		var middle := Vector2(own) + Vector2(0.5, 0.5)
		var places := {1: middle, 2: Vector2(beside) + Vector2(0.5, 0.5), 3: middle + Vector2(facing) * 0.35,
			4: middle + Vector2(facing) * 0.48, 5: Vector2(8.5, 15.5), 6: middle}
		var heights := {1: ledge, 2: ledge + dish, 3: ledge, 4: 0.0, 5: 0.0, 6: ledge}
		for id: int in places:
			world.items.append({"observed_id": id, "position": Vector2i(places[id] * Below.UNIT), "visible": id != 6, "last_seen_tick": 0,
				"name": "槍", "appearance": "spear", "identified": false})
		drive.frame()
		for id: int in places:
			var lying: Node3D = drive.view.objects._markers[id]
			if absf(lying.position.y - heights[id]) > 0.0001:
				return "looking %s: item %d lies at %s, not %s" % [facing, id, lying.position.y, heights[id]]
			var turn := Basis(Vector3.UP, atan2(facing.x, facing.y))
			if heights[id] > 0.0 and id != 6 and not lying.get_node("Body").basis.is_equal_approx(turn):
				return "looking %s: item %d is not turned with what it lies on" % [facing, id]
	return ""
