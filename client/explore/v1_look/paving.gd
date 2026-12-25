extends RefCounted
## How a town's paving lies, told from the ground around a cell alone, so that it comes out the
## same in whatever chunk the cell is drawn. A cart way is setts in rows across it, a footway flags
## in courses along it. A kerb parts the two, with a gutter on the carts' side; a lane that has no
## footway drains along its middle instead.

const Blocks := preload("res://explore/v1_look/blocks.gd")
const CARTWAY := "cartway"
const FOOTWAY := "footway"
## The first byte of how a cell lies: a cart way, a footway, and below ground a cell of a laid floor
## or of the earth where the two meet.
const WHEELS := 1
const FEET := 2
const FLOOR := 3
const EARTH := 4
## How far the ground around a cell is read [cells].
const REACH := 3
## Its west, east, north and south side, as the bits of `kerb` and `open`.
const SIDES: Array[Vector2i] = [Vector2i.LEFT, Vector2i.RIGHT, Vector2i.UP, Vector2i.DOWN]
## Kerb stones, a hand high, stand on the footway [m].
const KERB_WIDTH := 0.17
const KERB_HEIGHT := 0.13
const KERB_STONE := Color("6f6a64")

static var _kerbs: Array[ArrayMesh] = []


## What the ground shader reads of a paved cell: WHEELS or FEET, whether it runs north and south,
## its sides with a kerb and, four bits on, those where the paving ends, and whether a gutter runs
## along its middle. `ground_at` gives the name of the ground of a cell next to this one by so
## much, and "" where the land ends.
static func lie(ground_at: Callable) -> PackedByteArray:
	var kind: String = ground_at.call(Vector2i.ZERO)
	var other := FOOTWAY if kind == CARTWAY else CARTWAY
	var runs: Array[int] = []
	var kerb := 0
	var open := 0
	for i in SIDES.size():
		var run := 0
		while run < REACH and ground_at.call(SIDES[i] * (run + 1)) == kind:
			run += 1
		runs.append(run)
		var beside: String = ground_at.call(SIDES[i])
		if beside == other:
			kerb |= 1 << i
		elif beside not in [kind, "road", "unknown", ""]:
			open |= 1 << i
	var turned := runs[2] + runs[3] > runs[0] + runs[1]
	var across := 0 if turned else 2
	var middle := kind == CARTWAY and runs[across] == 1 and runs[across + 1] == 1
	for i in [across, across + 1]:
		middle = middle and ground_at.call(SIDES[i] * 2) not in [FOOTWAY, "unknown"]
	return PackedByteArray([WHEELS if kind == CARTWAY else FEET, 1 if turned else 0, kerb | open << 4, 1 if middle else 0])


## A laid floor does not fade into the earth: its outer slabs end. Tells the cells that touch the
## other of the two, even by a corner, on which sides it lies; nothing to any other.
static func floor_edge(ground_at: Callable) -> PackedByteArray:
	var kind: String = ground_at.call(Vector2i.ZERO)
	if kind not in ["stone", "dirt"]:
		return PackedByteArray()
	var other := "dirt" if kind == "stone" else "stone"
	var sides := 0
	for i in SIDES.size():
		if ground_at.call(SIDES[i]) == other:
			sides |= 1 << i
	if sides == 0 and [Vector2i(-1, -1), Vector2i(1, -1), Vector2i(-1, 1), Vector2i.ONE].all(
			func(by: Vector2i) -> bool: return ground_at.call(by) != other):
		return PackedByteArray()
	return PackedByteArray([FLOOR if kind == "stone" else EARTH, 0, sides, 0])


## A metre of kerb: two stones along x, on the side of +z.
static func kerb(variant: int) -> ArrayMesh:
	if _kerbs.is_empty():
		for i in 3:
			var b := Blocks.new()
			for stone in 2:
				var tone := KERB_STONE.darkened(0.04 * ((i * 2 + stone * 3) % 5))
				b.box(Vector3(stone * 0.5 - 0.488, -0.05, 0.0), Vector3(stone * 0.5 - 0.012, KERB_HEIGHT, KERB_WIDTH), tone)
			_kerbs.append(b.mesh())
	return _kerbs[variant % _kerbs.size()]


## Where the kerb on side `i` of the unit cell at `corner` stands, whose north-west, north-east,
## south-west and south-east corners are so high. It follows the slope of that side.
static func kerb_place(i: int, corner: Vector2, h: PackedFloat32Array) -> Transform3D:
	var ends: Array = [[Vector2(0, 1), Vector2.ZERO, h[2], h[0]], [Vector2(1, 0), Vector2.ONE, h[1], h[3]],
			[Vector2.ZERO, Vector2(1, 0), h[0], h[1]], [Vector2.ONE, Vector2(0, 1), h[3], h[2]]][i]
	var from: Vector2 = ends[0]
	var to: Vector2 = ends[1]
	var inward := Vector2(-SIDES[i])
	var middle := corner + (from + to) * 0.5
	# Where two kerbs meet at a corner their tops may not lie in one plane.
	var lift := 0.0 if i < 2 else 0.004
	return Transform3D(Basis(Vector3(to.x - from.x, ends[3] - ends[2], to.y - from.y), Vector3.UP, Vector3(inward.x, 0, inward.y)),
			Vector3(middle.x, (ends[2] + ends[3]) * 0.5 + lift, middle.y))
