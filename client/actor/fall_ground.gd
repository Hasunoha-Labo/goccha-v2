extends RefCounted
## The ground and the things standing about one spot, as a falling body meets them: read once,
## when the body falls, and never again, so a cell the character comes to know later cannot move
## a body that already lies there. Everything is in metres from that spot, axes as the world's.
##
## A cell the character does not know is solid, as are a cliff, water, a stair and the land's
## edge: a body neither shows what is there nor lies where nobody can reach it. The spot's own
## cell never is.
##
## The ground has no edges: a part that crossed one would be deep in it at once, and thrown up.
## So the ground goes on under what is solid, and a flight of stairs the body stands on is a ramp
## from the floor at its foot, between walls where its rails and its back are. That is the stair
## that fills one cell, its back to the north. One of a cell or more, whichever way it leads
## (flight_view.gd), carries nobody: all its cells are solid, as the world tells of them.

## Cells read to each side of the spot's own: the way a body may be driven and its length.
const AROUND := 2
const ACROSS := AROUND * 2 + 1
const CELLS := Rect2i(0, 0, ACROSS, ACROSS)
const WAYS: Array[Vector2i] = [Vector2i.LEFT, Vector2i.RIGHT, Vector2i.UP, Vector2i.DOWN]
## What stands lower than the first, or begins higher than the second, is in no body's way [m].
const LOW := 0.2
const HIGH := 1.6
## Ground this even is level [m].
const EVEN := 0.0005
## About the middle of a stair's cell [m]: where along it a flight is looked at to tell how steep
## it is, how far it reaches to the sides and the back, and how far its treads do, between the
## rails and before the wall.
const FLIGHT_LOOK := 0.3
const FLIGHT_REACH := Vector2(0.444, 0.414)
const TREADS_REACH := Vector2(0.34, 0.34)

## Whether all the ground a body can lie on is at the height of the spot.
var level := true
## The highest ground here.
var highest := 0.0
## What stands about, seen from above (x and z), and which of its sides (-x, +x, -z, +z) are
## open: a body caught between two solid things leaves by a side that leads out.
var solids: Array[Rect2] = []
var ways_out: Array[PackedByteArray] = []
## Heights of each cell's corners, north-west, north-east, south-west, south-east, row by row.
var _corners := PackedFloat32Array()
## Per cell whether a body can lie there: the cells whose own heights count.
var _open := PackedByteArray()
## The rails and the back of the flight the spot is on, through the cells beyond them.
var _walls: Array[Rect2] = []
## The north-west corner of the cells read.
var _from := Vector2.ZERO


## `read` tells of a cell: {} when it is not known, else {corners: Vector4 of heights [m], solid:
## bool, boxes: Array[AABB]}, all in the world's own place.
func _init(spot: Vector3, read: Callable) -> void:
	var own := Vector2i(floori(spot.x), floori(spot.z))
	_from = Vector2(own.x - AROUND - spot.x, own.y - AROUND - spot.z)
	for row in ACROSS:
		for column in ACROSS:
			var cell := own + Vector2i(column - AROUND, row - AROUND)
			_take(cell, cell == own, spot, read.call(cell))
	if not level:
		_join()
	for solid in solids:
		ways_out.append(_open_sides(solid))


## Reads a cell of the land the character knows (land_view.gd); `taken` has as keys the cells that
## something put there fills, such as a chest. `flight` is how high the corners of a stair's cell
## are for who stands on it.
static func of_land(land: Node3D, taken := {}) -> Callable:
	return func(cell: Vector2i) -> Dictionary:
		if not land.has_seen(cell) or not land.terrain.covers(cell):
			return {}
		var steps: Vector4i = land.terrain.corners(cell)
		var known := {"corners": Vector4(steps) * land.step_metres, "boxes": land.standing_in(cell),
			"solid": taken.has(cell) or land.terrain.blocks_feet(cell) or land.is_stair(cell)
					or land.is_flight(cell)}
		if land.is_stair(cell):
			known.flight = _ramp(land, cell, known.corners)
		return known


## The flight in `cell` as a ramp from the floor at its foot, along its middle.
static func _ramp(land: Node3D, cell: Vector2i, floor_corners: Vector4) -> Vector4:
	var middle := Vector3(cell.x + 0.5, 0.0, cell.y + 0.5)
	var north := middle + Vector3.FORWARD * FLIGHT_LOOK
	var south := middle + Vector3.BACK * FLIGHT_LOOK
	var high: float = land.on_ground(north, north).y
	var low: float = land.on_ground(south, south).y
	var back := high + (high - low) * (0.5 - FLIGHT_LOOK) / (2.0 * FLIGHT_LOOK)
	return Vector4(back, back, floor_corners.z, floor_corners.w)


func _take(cell: Vector2i, own: bool, spot: Vector3, known: Dictionary) -> void:
	var place := Rect2(cell.x - spot.x, cell.y - spot.z, 1.0, 1.0)
	var middle := place.get_center()
	var open: bool = own or not (known.is_empty() or known.solid)
	_open.append(1 if open else 0)
	if not open:
		solids.append(place)
	var corners := Vector4.ONE * spot.y
	if own and known.has("flight"):
		if absf(middle.x) > FLIGHT_REACH.x or middle.y > FLIGHT_REACH.y:
			# It stands on the floor beside the flight or behind it, and does not get under it.
			corners = known.corners
			solids.append(Rect2(middle - FLIGHT_REACH, FLIGHT_REACH * 2.0))
		else:
			corners = known.flight
			_shut_in_flight(middle)
	elif open and not (known.is_empty() or known.solid):
		corners = known.corners
		for box: AABB in known.boxes:
			if box.end.y - spot.y > LOW and box.position.y - spot.y < HIGH:
				solids.append(Rect2(box.position.x - spot.x, box.position.z - spot.z, box.size.x, box.size.z))
	for i in 4:
		var height := corners[i] - spot.y
		_corners.append(height)
		highest = maxf(highest, height)
		level = level and absf(height) < EVEN


## The rails and the back of a flight about `middle`, as walls that go on through the cells beyond.
func _shut_in_flight(middle: Vector2) -> void:
	var rail := Vector2(1.5 - TREADS_REACH.x, 1.0)
	_walls = [Rect2(middle.x - 1.5, middle.y - 1.5, 3.0, 1.5 - TREADS_REACH.y),
		Rect2(middle - Vector2(1.5, 0.5), rail), Rect2(middle + Vector2(TREADS_REACH.x, -0.5), rail)]


## Takes the edges out of the ground. A cell about the spot's own that does not meet it, as beside a
## flight, is shut. Where no body gets from the spot, the ground of the cells it does get to goes on.
func _join() -> void:
	var own := AROUND * ACROSS + AROUND
	var heights := {}
	_mark(own, heights)
	for row in range(AROUND - 1, AROUND + 2):
		for column in range(AROUND - 1, AROUND + 2):
			var cell := row * ACROSS + column
			if _open[cell] and not _meets(cell, heights):
				_open[cell] = 0
				solids.append(Rect2(_from + Vector2(column, row), Vector2.ONE))
	# What stands behind a flight's walls is part of them, or there would be a way out through it.
	solids = solids.filter(func(solid: Rect2) -> bool:
		return not _walls.any(func(wall: Rect2) -> bool: return wall.grow(EVEN).encloses(solid)))
	solids.append_array(_walls)
	var reached: Array[int] = [own]
	for cell in reached:
		_mark(cell, heights)
		for way: Vector2i in WAYS:
			var beside := Vector2i(cell % ACROSS, cell / ACROSS) + way
			var next := beside.y * ACROSS + beside.x
			if CELLS.has_point(beside) and _open[next] and not next in reached:
				reached.append(next)
	_go_on(heights)
	for cell in _open.size():
		if not cell in reached:
			for i in 4:
				_corners[cell * 4 + i] = heights[_corner(cell, i)]


## Fills in the corners `heights` lacks, from those it has outwards: each the mean of its neighbours.
static func _go_on(heights: Dictionary) -> void:
	while heights.size() < (ACROSS + 1) * (ACROSS + 1):
		var next := {}
		for y in ACROSS + 1:
			for x in ACROSS + 1:
				var at := Vector2i(x, y)
				var about := WAYS.filter(func(way: Vector2i) -> bool: return heights.has(at + way))
				if heights.has(at) or about.is_empty():
					continue
				next[at] = about.reduce(func(sum: float, way: Vector2i) -> float: return sum + heights[at + way], 0.0) / about.size()
		heights.merge(next)


## The corner `i` of a cell, counted from the north-west one of all.
static func _corner(cell: int, i: int) -> Vector2i:
	return Vector2i(cell % ACROSS + i % 2, cell / ACROSS + i / 2)


## Notes how high the corners of a cell are, where nothing has yet.
func _mark(cell: int, heights: Dictionary) -> void:
	for i in 4:
		heights.get_or_add(_corner(cell, i), _corners[cell * 4 + i])


func _meets(cell: int, heights: Dictionary) -> bool:
	return range(4).all(func(i: int) -> bool:
		var height := _corners[cell * 4 + i]
		return absf(heights.get(_corner(cell, i), height) - height) < EVEN)


func _open_sides(solid: Rect2) -> PackedByteArray:
	var middle := solid.get_center()
	var out := PackedByteArray()
	for beside: Vector2 in [Vector2(solid.position.x - 0.01, middle.y), Vector2(solid.end.x + 0.01, middle.y),
			Vector2(middle.x, solid.position.y - 0.01), Vector2(middle.x, solid.end.y + 0.01)]:
		out.append(0 if solids.any(func(other: Rect2) -> bool: return other.has_point(beside)) else 1)
	return out


## Height of the ground, split along each cell's north-west to south-east diagonal as it is drawn
## (v1_look/kit.gd ground_height).
func height(x: float, z: float) -> float:
	if level:
		return 0.0
	var column := clampi(floori(x - _from.x), 0, ACROSS - 1)
	var row := clampi(floori(z - _from.y), 0, ACROSS - 1)
	var u := clampf(x - _from.x - column, 0.0, 1.0)
	var v := clampf(z - _from.y - row, 0.0, 1.0)
	var i := (row * ACROSS + column) * 4
	var nw := _corners[i]
	var se := _corners[i + 3]
	if u >= v:
		return nw + (_corners[i + 1] - nw) * u + (se - _corners[i + 1]) * v
	return nw + (se - _corners[i + 2]) * u + (_corners[i + 2] - nw) * v
