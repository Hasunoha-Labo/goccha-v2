extends SceneTree
## The places of things in the window: packed once, holes kept, arrivals in the first room, packed
## anew only for another number of columns, and what is left of a stack where the stack lay.
const Grid := preload("loot_grid.gd")
const Loot := preload("loot_rows.gd")
const RowsTest := preload("loot_rows_test.gd")
const BagRows := preload("res://explore/inventory/bag_rows.gd")
const Runner := preload("res://explore/tests/case_runner.gd")


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	await Runner.run(self, [_packs, _keeps, _repacks, _wide, _stack, _never_over],
			func() -> void: pass,
			func(count: int) -> String: return "loot grid: %d cases" % count)


static func _rows(sizes: Dictionary, changes := {}) -> Array[BagRows.Row]:
	return Loot.read(RowsTest.good_loot(sizes.keys().map(func(id: int) -> Dictionary:
		return RowsTest.good_row(id, {"width": sizes[id].x, "height": sizes[id].y}.merged(changes.get(id, {}), true))))).rows


## Large things first; of two alike the first the world names.
func _packs() -> String:
	var grid := Grid.new()
	grid.follow(_rows({1: Vector2i(1, 1), 2: Vector2i(2, 2), 3: Vector2i(1, 4), 4: Vector2i(2, 2), 5: Vector2i(1, 1)}), 4)
	var expected := {3: Vector2i(0, 0), 2: Vector2i(1, 0), 4: Vector2i(1, 2), 1: Vector2i(3, 0), 5: Vector2i(3, 1)}
	for id: int in expected:
		if grid.cells[id] != expected[id]:
			return "%s" % grid.cells
	return "" if grid.lines() == 4 else "%d lines" % grid.lines()


func _keeps() -> String:
	var grid := Grid.new()
	grid.follow(_rows({1: Vector2i(2, 2), 2: Vector2i(1, 2), 3: Vector2i(1, 1)}), 4)
	grid.follow(_rows({2: Vector2i(1, 2), 3: Vector2i(1, 1)}), 4)
	if grid.cells != {2: Vector2i(2, 0), 3: Vector2i(3, 0)}:
		return "with the largest gone: %s" % grid.cells
	# The big one goes below, the small one into the hole.
	grid.follow(_rows({2: Vector2i(1, 2), 3: Vector2i(1, 1), 4: Vector2i(1, 1), 5: Vector2i(3, 1)}), 4)
	return "" if grid.cells == {2: Vector2i(2, 0), 3: Vector2i(3, 0), 4: Vector2i(0, 0), 5: Vector2i(0, 2)} \
			else "arrivals: %s" % grid.cells


func _repacks() -> String:
	var grid := Grid.new()
	var rows := _rows({1: Vector2i(2, 2), 2: Vector2i(1, 2), 3: Vector2i(1, 1)})
	grid.follow(rows, 4)
	grid.follow(rows.slice(1), 4)
	grid.follow(rows.slice(1), 3)
	return "" if grid.cells == {2: Vector2i(0, 0), 3: Vector2i(1, 0)} else "%s" % grid.cells


func _wide() -> String:
	var grid := Grid.new()
	grid.follow(_rows({1: Vector2i(3, 1)}), 2)
	return "" if grid.columns == 3 and grid.cells[1] == Vector2i.ZERO else "%d columns, %s" % [grid.columns, grid.cells]


## What stays of a stack answers by its next piece. Another thing alike, or a larger stack, is none.
func _stack() -> String:
	for expected: Array in [[{"count": 2}, Vector2i(2, 0)], [{"count": 3}, Vector2i(0, 0)],
			[{"count": 2, "name": "別の品"}, Vector2i(0, 0)]]:
		var grid := Grid.new()
		grid.follow(_rows({1: Vector2i(2, 2), 2: Vector2i(1, 1)}, {2: {"count": 3}}), 4)
		grid.follow(_rows({7: Vector2i(1, 1)}, {7: expected[0]}), 4)
		if grid.cells != {7: expected[1]}:
			return "%s lies on %s" % [expected[0], grid.cells]
	# Of two alike the first is emptied first, so the rest is the second's.
	var twins := Grid.new()
	twins.follow(_rows({1: Vector2i(1, 1), 2: Vector2i(1, 1)}, {1: {"count": 2}, 2: {"count": 2}}), 4)
	var second: Vector2i = twins.cells[2]
	twins.follow(_rows({7: Vector2i(1, 1)}, {7: {"count": 1}}), 4)
	return "" if twins.cells == {7: second} else "the rest of the second lies on %s, not %s" % [twins.cells, second]


## Whatever comes and goes, nothing lies over another thing or past the last column.
func _never_over() -> String:
	var dice := RandomNumberGenerator.new()
	dice.seed = 7
	var grid := Grid.new()
	var sizes := {}
	for step in 200:
		sizes[1000 + step] = Vector2i(dice.randi_range(1, 3), dice.randi_range(1, 4))
		if sizes.size() > 12:
			sizes.erase(sizes.keys()[dice.randi_range(0, 12)])
		grid.follow(_rows(sizes), dice.randi_range(4, 8) if step % 50 == 0 else grid.columns)
		var taken := {}
		for id: int in sizes:
			for x in sizes[id].x:
				for y in sizes[id].y:
					var cell: Vector2i = grid.cells[id] + Vector2i(x, y)
					if taken.has(cell) or cell.x < 0 or cell.x >= grid.columns:
						return "step %d: %s on %s" % [step, sizes, grid.cells]
					taken[cell] = true
	return ""
