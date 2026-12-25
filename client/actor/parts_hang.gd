extends RefCounted
## What sways on a composed character (#229): which cells of a look hang from the body, how they
## are bound to the joints parts_sway.gd turns, and what they may not swing into.
##
## character_parts.gd gives each hanging piece a region of its own, FIRST and up, from its place in
## the parts list; parts_contract.gd makes the skin contract answer for those regions. The joints are
## extra binds of the skin a figure is drawn with, so no bone is added to the skeleton.

const SkinContract := preload("res://actor/skin_contract.gd")

## The first region of a hanging piece: PER_PART for each part, the drawn shape's pieces and then
## the carried one's.
const FIRST := 16
const PER_PART := 4
const CARRIED := 2
## The binds of a figure with something that hangs: JOINTS for the tail, then for each ear.
const JOINTS := 4
const CHAINS := 3
## What a tail is kept out of: name -> the baked bone that carries it.
const WALLS := {"hips": "pelvis", "trunk": "chest", "head": "head"}
## The map from below of each wall that has one.
const UNDER := {"trunk": "under_trunk", "head": "under_head"}
## Rows of the trunk below this go with the hips (the skin contract's torso blend).
const WAIST_Z := 8
## The box of the walls' maps (lattice x, y, z), and how far back a wall is where there is none.
const LOW := Vector3i(-12, 0, -4)
const SIZE := Vector3i(24, 20, 36)
const NOTHING := 0.0
const NOTHING_ABOVE := 40.0
## How far back a striding or turning leg comes: up to this row, this y.
const STRIDE := Vector2i(4, 7)
## The heels of a stride with the air behind them that keeps a tail from looking pierced: up to this
## y and this z. Set by client/actor/tests/parts_stride_test.gd, which every tail passes with it.
const HEELS := Vector2(6.0, 4.0)
## Cells nearer the root than this stay where they are.
const LEVER := 2.0
## Points of each segment that are held against the walls.
const PROBES := 10
## Points of each segment that are held against what is over it.
const PROBES_UP := 6

## Region -> {"way": cell -> cells from the root, "segment": cells of the way a joint has, "count"}.
static var _pieces: Dictionary[int, Dictionary] = {}
static var _gate := Mutex.new()


## Reads the hang of one shape of a part file, its cells in the file's order, whose first piece has
## the region `first`. Returns {"region": cell -> region, "pieces": as in the file}.
static func read(cells: Array, hang: Dictionary, first: int) -> Dictionary:
	var regions := {}
	var found: Array[Dictionary] = []
	for piece: Dictionary in hang.pieces:
		var count: int = piece.joints.size() - 1
		found.append({"way": {}, "segment": maxf(float(piece.reach[-1]) / count, 0.5), "count": count})
	for i in cells.size():
		var number := int(hang.along[i])
		@warning_ignore("integer_division")
		var piece := number / 100
		regions[cells[i]] = first + piece
		found[piece].way[cells[i]] = number % 100
	_gate.lock()
	for i in found.size():
		_pieces[first + i] = found[i]
	_gate.unlock()
	return {"region": regions, "pieces": hang.pieces}


static func piece(region: int) -> Dictionary:
	_gate.lock()
	var found := _pieces[region]
	_gate.unlock()
	return found


## Regions of ears by the part's place in the list; filled by character_parts.gd catalog().
static var _ears := {}


static func number(place: int, ears: bool) -> int:
	var first := FIRST + place * PER_PART
	if ears:
		for i in PER_PART:
			_ears[first + i] = true
	return first


static func is_ear(region: int) -> bool:
	return _ears.has(region)


## Which chain of binds moves a region: 0 the tail, 1 and 2 the ears.
static func chain(region: int) -> int:
	return 1 + (region - FIRST) % PER_PART if is_ear(region) else 0


## What parts_sway.gd needs of a look: {"chains": [{chain, bone, piece, probes}], "walls"}, empty
## when nothing hangs. `figure` is cell -> region, `hangs` region -> piece of the part's file.
static func plan(figure: Dictionary, hangs: Dictionary) -> Dictionary:
	if hangs.is_empty():
		return {}
	var chains: Array[Dictionary] = []
	var tail := {}
	for region: int in hangs:
		chains.append({"chain": chain(region), "bone": "head" if is_ear(region) else "pelvis", "piece": hangs[region], "probes": []})
		if not is_ear(region):
			tail = chains[-1]
			tail.region = region
	if tail.is_empty():
		return {"chains": chains, "walls": {}}
	var walls := {}
	for wall: String in WALLS:
		walls[wall] = _flat(SIZE.x * SIZE.z, NOTHING)
	# The back piece and the hair also from below: z of the lowest cell, by x and y.
	for wall: String in UNDER:
		walls[UNDER[wall]] = _flat(SIZE.x * SIZE.y, NOTHING_ABOVE)
	for x in range(-5, 5):
		for z in range(LOW.z, STRIDE.x + 1):
			walls.hips[(x - LOW.x) * SIZE.z + z - LOW.z] = float(STRIDE.y)
	for cell: Vector3i in figure:
		var region: int = figure[cell]
		var at := cell - LOW
		if region >= FIRST or at.y < 0:
			continue
		var wall := ""
		match region:
			SkinContract.REGION_HEAD:
				wall = "head"
			SkinContract.REGION_PACK:
				wall = "trunk"
			SkinContract.REGION_TORSO, SkinContract.REGION_CAPE:
				wall = "trunk" if cell.z >= WAIST_Z else "hips"
			SkinContract.REGION_ROBE_L, SkinContract.REGION_ROBE_R, SkinContract.REGION_LEG_L, SkinContract.REGION_LEG_R:
				wall = "hips"
		if wall != "":
			var back := at.x * SIZE.z + at.z
			walls[wall][back] = maxf(walls[wall][back], cell.y + 1.0)
			if region in [SkinContract.REGION_PACK, SkinContract.REGION_HEAD]:
				var low := at.x * SIZE.y + at.y
				var under: PackedFloat32Array = walls[UNDER[wall]]
				under[low] = minf(under[low], cell.z)
				walls[UNDER[wall]] = under
	tail.room = _room(tail)
	tail.probes = _probes(figure, tail.region, walls)
	return {"chains": chains, "walls": walls}


static func _flat(count: int, value: float) -> PackedFloat32Array:
	var out := PackedFloat32Array()
	out.resize(count)
	out.fill(value)
	return out


## For each segment, the turn about the root, in radians, that brings it or what it carries to the
## heels of a stride.
static func _room(tail: Dictionary) -> PackedFloat32Array:
	var joint: Array = tail.piece.joints[0]
	var root := Vector2(joint[1], joint[2])
	var hanging := piece(tail.region)
	var out := _flat(hanging.count, INF)
	for cell: Vector3i in hanging.way:
		var lever := root.distance_to(Vector2(cell.y + 0.5, cell.z + 0.5))
		if lever < LEVER:
			continue
		var away := Vector2(maxf(cell.y - HEELS.x, 0.0), maxf(cell.z - HEELS.y, 0.0)).length()
		var segment := mini(int(hanging.way[cell] / hanging.segment), hanging.count - 1)
		# A segment takes along those behind it.
		for k in segment + 1:
			out[k] = minf(out[k], away / lever)
	return out


## For each segment of the tail, lattice points spread over its side towards the body, and over what
## of its upper side the back piece or the hair is above.
static func _probes(figure: Dictionary, region: int, walls: Dictionary) -> Array:
	var piece := piece(region)
	var facing: Array[Dictionary] = []
	var upper: Array[Dictionary] = []
	for k: int in piece.count:
		facing.append({})
		upper.append({})
	for cell: Vector3i in piece.way:
		if figure.get(cell) != region:
			continue
		var segment := mini(int(piece.way[cell] / piece.segment), piece.count - 1)
		var side := Vector2i(cell.x, cell.z)
		var front := Vector3(cell.x + 0.5, cell.y, cell.z + 0.5)
		if front.y < facing[segment].get(side, Vector3.INF).y:
			facing[segment][side] = front
		var spot := (cell.x - LOW.x) * SIZE.y + cell.y - LOW.y
		if cell.z < maxf(_over(walls.under_trunk[spot]), _over(walls.under_head[spot])):
			var column := Vector2i(cell.x, cell.y)
			var top := Vector3(cell.x + 0.5, cell.y + 0.5, cell.z + 1)
			if top.z > upper[segment].get(column, -Vector3.INF).z:
				upper[segment][column] = top
	var out := []
	for k: int in piece.count:
		out.append(_spread(facing[k].values(), PROBES) + _spread(upper[k].values(), PROBES_UP))
	return out


static func _over(low: float) -> float:
	return low if low < NOTHING_ABOVE else -INF


## `count` of the points, each as far as can be from those before it.
static func _spread(left: Array, count: int) -> Array:
	var kept := []
	while kept.size() < count and not left.is_empty():
		var best := 0
		var most := -1.0
		for i in left.size():
			var near := INF
			for other: Vector3 in kept:
				near = minf(near, other.distance_squared_to(left[i]))
			if near > most:
				most = near
				best = i
		kept.append(left.pop_at(best))
	return kept
