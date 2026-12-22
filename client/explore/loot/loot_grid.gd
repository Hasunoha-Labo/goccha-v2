extends RefCounted
## Where each thing lies in the window over a body or the ground. The world knows no places there,
## so the window packs them once as it opens and then leaves them alone: a thing taken leaves its
## hole, a new one goes into the first room for it, and only another number of columns packs anew.
## Rows below the window's are scrolled to, so there is always room.

const BagRows := preload("res://explore/inventory/bag_rows.gd")

var columns := 0
## Thing -> its top left cell.
var cells: Dictionary[int, Vector2i] = {}
var _lying: Dictionary[int, BagRows.Row] = {}


## Follows the newest rows. A thing wider than `wide` columns widens the grid.
func follow(rows: Array[BagRows.Row], wide: int) -> void:
	for row in rows:
		wide = maxi(wide, row.size.x)
	if wide != columns:
		columns = wide
		cells.clear()
		_lying.clear()
	var now: Dictionary[int, BagRows.Row] = {}
	for row in rows:
		now[row.id] = row
	var came: Array[BagRows.Row] = rows.filter(func(row: BagRows.Row) -> bool: return not _lying.has(row.id))
	var before := _lying.keys()
	# Taking all empties the first of two alike first, so what is left is the last one's.
	before.reverse()
	for id: int in before:
		if now.has(id):
			continue
		# What is left of a stack answers by its next piece and stays where the stack lay.
		for row in came:
			if _rest_of(row, _lying[id]):
				cells[row.id] = cells[id]
				came.erase(row)
				break
		cells.erase(id)
	_lying = now
	# Large things first, and of two alike the one the world names first.
	came.sort_custom(func(a: BagRows.Row, b: BagRows.Row) -> bool:
		var sizes := [a.size.x * a.size.y, a.size.y, -rows.find(a)]
		var others := [b.size.x * b.size.y, b.size.y, -rows.find(b)]
		return sizes > others)
	for row in came:
		cells[row.id] = _room_for(row.size)


## How many rows the things reach down.
func lines() -> int:
	var lowest := 0
	for id in cells:
		lowest = maxi(lowest, cells[id].y + _lying[id].size.y)
	return lowest


static func _rest_of(row: BagRows.Row, stack: BagRows.Row) -> bool:
	return row.count < stack.count and [row.name, row.appearance, row.slot, row.size, row.identified, row.description] \
			== [stack.name, stack.appearance, stack.slot, stack.size, stack.identified, stack.description]


func _room_for(size: Vector2i) -> Vector2i:
	var at := Vector2i.ZERO
	while not cells.keys().all(func(id: int) -> bool:
			return not Rect2i(cells[id], _lying[id].size).intersects(Rect2i(at, size))):
		at.x += 1
		if at.x + size.x > columns:
			at = Vector2i(0, at.y + 1)
	return at
