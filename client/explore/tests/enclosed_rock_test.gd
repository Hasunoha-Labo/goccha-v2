extends SceneTree
## Rock told from the walls about it is rock: over the simulation's own floors, walked from the
## way up to every room, no cell the field fills in is open. What each cell truly holds is read
## here alone.
##
## dungeon_floors.txt holds floors of `goccha-sim` as written out at 0a642e34, one a line: name of
## the row, kind of place, world seed, width, height, the way up and the rooms' middles as x,y,
## and the rows from the north, in hexadecimal, a set bit for each open cell and the east lowest.
## They are all four kinds of the seeds 0 to 5, and every floor of the seeds 0 to 999 on which
## filling a cell with rock on two sides that meet and between them, the rule before this one,
## paints over an open cell: the `corner` rows.

const Field := preload("res://explore/cave/cave_field.gd")
const Cases := preload("res://explore/tests/case_runner.gd")
const FLOORS := "res://explore/tests/dungeon_floors.txt"
## Sight below ground [cells].
const SIGHT := 18

var _told := 0
var _floors := 0


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	await Cases.run(self, [_no_open_cell_is_filled], func() -> void: pass,
			func(_count: int) -> String: return "enclosed rock: %d cells filled on %d floors, none open" % [_told, _floors])


func _no_open_cell_is_filled() -> String:
	for line in FileAccess.get_file_as_string(FLOORS).split("\n", false):
		var failed := _walk(line.split(" "))
		if failed != "":
			return failed
		_floors += 1
	return "" if _floors >= 40 and _told >= 200 else "only %d cells were filled on %d floors" % [_told, _floors]


func _walk(row: PackedStringArray) -> String:
	var size := Vector2i(int(row[3]), int(row[4]))
	var open: Dictionary[Vector2i, bool] = {}
	var bits := row[6].split(",")
	for y in size.y:
		var cells := bits[y].hex_to_int()
		for x in size.x:
			if cells >> (size.x - 1 - x) & 1:
				open[Vector2i(x, y)] = true
	var field := Field.new(size)
	var known: Dictionary[Vector2i, bool] = {}
	var at := Vector2i(-1, -1)
	for stop in row[5].split(";"):
		var goal := Vector2i(int(stop.get_slice(",", 0)), int(stop.get_slice(",", 1)))
		if at.x < 0:
			at = goal
		var ways := _ways(open, goal)
		while true:
			var changed := field.learn(_seen(open, known, at))
			for cell in changed:
				if field.kind(cell) == Field.ENCLOSED:
					_told += 1
					if open.has(cell):
						return "%s %s of seed %s: from %s the open cell %s is filled" % [row[0], row[1], row[2], at, cell]
			if at == goal:
				break
			at = ways[at]
	return ""


## The next cell from each open cell on a shortest way to `goal`.
static func _ways(open: Dictionary[Vector2i, bool], goal: Vector2i) -> Dictionary[Vector2i, Vector2i]:
	var ways: Dictionary[Vector2i, Vector2i] = {goal: goal}
	var reached: Array[Vector2i] = [goal]
	for cell in reached:
		for side in Field.BESIDE:
			if open.has(cell + side) and not ways.has(cell + side):
				ways[cell + side] = cell
				reached.append(cell + side)
	return ways


## Land seen from `eye` for the first time, as the port gives it: the open cells in sight and
## the rock that touches them.
static func _seen(open: Dictionary[Vector2i, bool], known: Dictionary[Vector2i, bool], eye: Vector2i) -> Dictionary:
	var found := {}
	var clear: Dictionary[Vector2i, bool] = {Vector2i.ZERO: true}
	for y in range(-SIGHT, SIGHT + 1):
		for x in range(-SIGHT, SIGHT + 1):
			var way := Vector2i(x, y)
			var cell := eye + way
			if known.has(cell) or way.length_squared() > SIGHT * SIGHT or not _clear(open, eye, way, clear):
				continue
			known[cell] = true
			found[cell] = {"ground": "stone", "visible": true}
			for side in Field.AROUND:
				if not open.has(cell + side) and not known.has(cell + side):
					known[cell + side] = true
					found[cell + side] = {"ground": "rock", "visible": true}
	return found


## Whether the cell `way` from `eye` is open and seen, by the simulation's own rule (detail() and
## ray_clear() in goccha-sim's knowledge.rs): the line between the two middles enters only such
## cells, and passes a corner where one of the two beside it is such. Each asks only nearer ones,
## whose answers `clear` keeps.
static func _clear(open: Dictionary[Vector2i, bool], eye: Vector2i, way: Vector2i, clear: Dictionary[Vector2i, bool]) -> bool:
	if not clear.has(way):
		clear[way] = open.has(eye + way) and _in_line(open, eye, way, clear)
	return clear[way]


static func _in_line(open: Dictionary[Vector2i, bool], eye: Vector2i, way: Vector2i, clear: Dictionary[Vector2i, bool]) -> bool:
	var turn := way.sign()
	var far := way.abs()
	var at := Vector2i.ZERO
	while at != far:
		if not _clear(open, eye, at * turn, clear):
			return false
		var next := (2 * at.x + 1) * far.y - (2 * at.y + 1) * far.x
		if next == 0 and not _clear(open, eye, (at + Vector2i.RIGHT) * turn, clear) \
				and not _clear(open, eye, (at + Vector2i.DOWN) * turn, clear):
			return false
		if next <= 0:
			at.x += 1
		if next >= 0:
			at.y += 1
	return true
