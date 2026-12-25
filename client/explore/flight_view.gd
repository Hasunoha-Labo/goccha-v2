extends RefCounted
## The ways off a floor below that v1's one-cell model (StairView) does not cover: flights of
## steps as long as their height asks for, and ladders.
##
## A way is a row of the world's `stairs_snapshot().ways`. A flight begins past the cell one
## stands in to take it. One that leads up goes into the dark at the height the walls are cut
## at, as all else above that is not drawn; one that leads down goes under the floor, in a lined shaft.
## Shapes and colours follow the stone stairs of tools/art/furniture (stairs_stone).

const Blocks := preload("res://explore/v1_look/blocks.gd")
const Look := preload("res://explore/cave/cave_look.gd")
## Height of a step at most [m], as goccha-sim's flight.rs lays them, and of the slab on it.
const RISER := 0.125
const SLAB := 1.0 / 32.0
## How far the slab stands out over the step below [m].
const NOSING := 0.02
## They are cut from the stone about them, so they stand out from its walls no more than these do.
const TREAD := Color("7f7b76")
const FACE := Color("57534f")
const LINING := Color("45423f")
## The share of its light the deepest stone of a shaft has lost, and the height from which steps
## that go up lose theirs [m]: all of it where they are cut.
const DEEP := 0.8
const DIMS := 0.45
const WOOD := Color("907c5c")
const RUNG := Color("9d8865")
## The shaft's lining is this thick and stays this far under the floor beside it [m].
const THICK := 0.06
const UNDER := 0.01


static func is_flight(way: Dictionary) -> bool:
	return way.has("towards")


## The cells without floor that belong to a flight whose stand is in `cell`, from the nearest on.
static func gap(way: Dictionary, cell: Vector2i) -> Array[Vector2i]:
	var cells: Array[Vector2i] = []
	for i in range(1, way.get("gap", 0) + 1):
		cells.append(cell + way.towards * i)
	return cells


## The flight about the middle of the cell one stands in to take it.
static func flight(way: Dictionary) -> ArrayMesh:
	var b := Blocks.new()
	var along := Vector3(way.towards.x, 0.0, way.towards.y)
	var risers := ceili(way.drop / RISER)
	var going := float(way.cells) / (risers - 1)
	var down: bool = way.leads == "down"
	for i in risers - 1:
		var top := -RISER * (i + 1) if down else RISER * (i + 1)
		var cut := top > Look.HEIGHT
		var lost: float = DEEP * -top / way.drop if down else smoothstep(DIMS, Look.HEIGHT, top)
		var start := 0.5 + going * i
		top = minf(top, Look.HEIGHT)
		var foot: float = -way.drop if down else 0.0
		# Past the cut there is only the dark it goes on into.
		_stone(b, along, start, start + going, Vector2(foot, top - SLAB), FACE.lerp(Look.DARK, lost))
		_stone(b, along, start - (0.0 if cut else NOSING), start + going, Vector2(top - SLAB, top),
				TREAD.lerp(Look.DARK, lost))
	if down:
		_line(b, along, way)
	return b.mesh()


## The walls of the shaft a flight goes down in, darker towards the bottom.
static func _line(b: Blocks, along: Vector3, way: Dictionary) -> void:
	var across := Vector3(-along.z, 0.0, along.x)
	var end := 0.5 + float(way.gap)
	var courses := ceili(way.drop / (RISER * 2.0))
	for i in courses:
		var high: float = -way.drop * i / courses - (UNDER if i == 0 else 0.0)
		var low: float = -way.drop * (i + 1) / courses
		var colour := LINING.darkened(DEEP * (i + 0.5) / courses)
		for side: float in [-0.5 - THICK, 0.5]:
			_block(b, along * 0.5 + across * side, along * end + across * (side + THICK), low, high, colour)
		_stone(b, along, end, end + THICK, Vector2(low, high), colour)
	_stone(b, along, 0.5 + way.cells, end, Vector2(-way.drop - SLAB, -way.drop), TREAD.darkened(DEEP))


## A block over the width of the cell, from `start` to `end` along the flight.
static func _stone(b: Blocks, along: Vector3, start: float, end: float, height: Vector2, colour: Color) -> void:
	if end - start <= 0.0:
		return
	var across := Vector3(-along.z, 0.0, along.x) * 0.5
	_block(b, along * start - across, along * end + across, height.x, height.y, colour)


static func _block(b: Blocks, from: Vector3, to: Vector3, low: float, high: float, colour: Color) -> void:
	b.box(Vector3(minf(from.x, to.x), low, minf(from.z, to.z)), Vector3(maxf(from.x, to.x), high, maxf(from.z, to.z)), colour)


## A ladder against the side `wall` of its cell, about the cell's middle. It goes on above the
## height the walls are cut at.
static func ladder(wall: Vector2i) -> ArrayMesh:
	var b := Blocks.new()
	var back := Vector3(wall.x, 0.0, wall.y)
	var across := Vector3(-back.z, 0.0, back.x)
	for side: float in [-0.22, 0.17]:
		_block(b, back * 0.36 + across * side, back * 0.41 + across * (side + 0.05), 0.0, Look.HEIGHT + 0.12, WOOD)
	for i in 6:
		var low := 0.12 + 0.19 * i
		_block(b, back * 0.37 - across * 0.17, back * 0.40 + across * 0.17, low, low + 0.04, RUNG)
	return b.mesh()
