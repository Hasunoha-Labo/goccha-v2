extends RefCounted
## What is worn over a body, a piece a file: res://actor/worn/<public appearance key>.json, which
## tools/art/worn.py writes and whose head says what stands in it. A piece has a lattice of its own and
## knows nothing of the hair and clothes under it, so any body can wear any of them, and several at once.
##
## `worn` below is what one body wears: [[key, whether it is broken]], each key once.

const HairTuck := preload("res://actor/hair_tuck.gd")
const SkinContract := preload("res://actor/skin_contract.gd")
const FOLDER := "res://actor/worn/"
## What a cell of a body is to what is worn over it (tools/art/wear.py KINDS): BODY is there whatever is
## worn, HAIR and CLOTHES give way, and what is on the BACK moves back.
enum Kind { BODY, HAIR, CLOTHES, BACK }
## The arm's rows below the shoulder move out; from BRIDGE up its inner column joins it to the trunk.
const SHOULDER := 12
const BRIDGE := 10
## The trunk's half width in cells of the body.
const HALF := 4
## Nothing worn on the trunk stands here: the head comes down there (tools/art/wear.py NAPE_Y).
const NAPE_Y := 1
const HEAD_Z := 13

## Whole or broken: the cells of the body's lattice it stands in, each with whether an arm takes it along, and
## its faces, eight numbers each.
class Shape:
	var fills: Dictionary[Vector3i, bool] = {}
	var faces := PackedInt32Array()


class Piece:
	## Its cells in one of the body's.
	var ratio := 1
	## The floor model its colours are taken from, and which of them share a surface.
	var model := ""
	var surfaces: Array = []
	var wide := Vector2.ZERO
	var inner := Vector2.ZERO
	var cape := 0
	var fit := {}
	var enters: Array[Vector3i] = []
	var whole := Shape.new()
	var broken := Shape.new()

	func shape(is_broken: bool) -> Shape:
		return broken if is_broken else whole


static var _files: Dictionary[String, bool] = {}
static var _pieces: Dictionary[String, Piece] = {}
## Held while `_pieces` is read or added to: a look may be worked out on a worker thread.
static var _gate := Mutex.new()


static func has(key: String) -> bool:
	return keys().has(key)


## Of everything that can be worn.
static func keys() -> Array[String]:
	if _files.is_empty():
		for file in DirAccess.get_files_at(FOLDER):
			if file.ends_with(".json"):
				_files[file.get_basename()] = true
	return _files.keys()


static func of(key: String) -> Piece:
	_gate.lock()
	if not _pieces.has(key):
		_pieces[key] = read(JSON.parse_string(FileAccess.get_file_as_string(FOLDER + key + ".json")))
	var found := _pieces[key]
	_gate.unlock()
	return found


## Has `key` stand for a piece made at run time, in the form of a file.
static func add(key: String, doc: Dictionary) -> void:
	keys()
	_gate.lock()
	_files[key] = true
	_pieces[key] = read(doc)
	_gate.unlock()


static func read(doc: Dictionary) -> Piece:
	var out := Piece.new()
	@warning_ignore("integer_division")
	out.ratio = int(doc.cells) / 32
	out.model = doc.model
	out.surfaces = doc.surfaces
	out.wide = Vector2(doc.wide[0], doc.wide[1])
	out.inner = Vector2(doc.inner[0], doc.inner[1])
	out.cape = int(doc.cape)
	out.fit = doc.fit
	for i in range(0, doc.enters.size(), 3):
		out.enters.append(Vector3i(int(doc.enters[i]), int(doc.enters[i + 1]), int(doc.enters[i + 2])))
	for row: Array in [[out.whole, doc.whole], [out.broken, doc.broken]]:
		var fills: Array = row[1].fills
		for i in range(0, fills.size(), 4):
			row[0].fills[Vector3i(int(fills[i]), int(fills[i + 1]), int(fills[i + 2]))] = int(fills[i + 3]) == 1
		row[0].faces = PackedInt32Array(row[1].faces)
	return out


## The whole cells each arm moves out for all of it ([left, right]): what is widest beside the trunk and what
## is thickest inside an arm have to pass each other.
static func room(worn: Array) -> Vector2i:
	var wide := Vector2.ZERO
	var inner := Vector2.ZERO
	for one: Array in worn:
		wide = wide.max(of(one[0]).wide)
		inner = inner.max(of(one[0]).inner)
	return Vector2i((wide + inner).ceil())


## How much farther an arm's part of this piece moves than it is drawn moved out already.
static func further(piece: Piece, by: Vector2i) -> Vector2i:
	return by - Vector2i((piece.wide + piece.inner).ceil())


## What the free arms keep clear of (wear_pose.gd): of `bare`, that of the body, and of each piece the farthest.
static func fit(bare: Dictionary, worn: Array) -> Dictionary:
	var out := bare.duplicate(true)
	for one: Array in worn:
		var its := of(one[0]).fit
		for name: String in out:
			if out[name] is Array:
				for side in 2:
					out[name][side] = maxf(out[name][side], its[name][side])
			else:
				out[name] = maxf(out[name], its[name])
	return out


## What is drawn of a body under what it wears: `bare` as cell -> [material, region, kind], of which clothes and
## hair give way where a piece stands, what is on the back moves back and the arms move out. `tuck` is
## worn_looks.json's. The one rule for every body; tools/art/worn.py says what it comes to for the wanderer.
static func under(bare: Dictionary, worn: Array, tuck: Dictionary) -> Dictionary:
	if worn.is_empty():
		return bare
	var out := bare.duplicate()
	var stands := {}
	var back := 0
	for one: Array in worn:
		back = maxi(back, of(one[0]).cape)
		for cell in of(one[0]).enters:
			stands[cell] = true
	for cell: Vector3i in stands:
		if out.has(cell) and out[cell][2] in [Kind.HAIR, Kind.CLOTHES]:
			out.erase(cell)
	_move_back(out, back, stands)
	var out_by := room(worn)
	_move_arms(out, out_by)
	var fills := _filled(worn, out_by, false)
	for cell: Vector3i in fills:
		out.erase(cell)
	# Where a piece broke off, the body is as it is without it, so that nothing opens it.
	var left := _filled(worn, out_by, true)
	if left.size() < fills.size():
		var moved := bare.duplicate()
		_move_arms(moved, out_by)
		for cell: Vector3i in fills:
			# The rows in which the arms join the trunk are as ever.
			var without := moved if cell.z < BRIDGE and _is_arm(moved.get(cell, bare.get(cell, [0, 0]))[1]) else bare
			if not left.has(cell) and without.has(cell):
				out[cell] = without[cell]
	_hide_hair(out, left, tuck)
	return out


## The cells all of it stands in once the arms are out, as it is by now or, not `broken`, as it was whole.
static func _filled(worn: Array, out_by: Vector2i, broken: bool) -> Dictionary:
	var out := {}
	for one: Array in worn:
		var piece := of(one[0])
		var more := further(piece, out_by)
		var fills := piece.shape(broken and one[1]).fills
		for cell: Vector3i in fills:
			out[cell + _aside(cell.x, more) if fills[cell] else cell] = true
	return out


static func _aside(x: int, by: Vector2i) -> Vector3i:
	return Vector3i(-by.x if x < 0 else by.y, 0, 0)


static func _is_arm(region: int) -> bool:
	return region == SkinContract.REGION_ARM_L or region == SkinContract.REGION_ARM_R


static func _move_back(cells: Dictionary, by: int, stands: Dictionary) -> void:
	if by == 0:
		return
	var moved := {}
	for cell: Vector3i in cells.keys():
		if cells[cell][2] == Kind.BACK:
			moved[cell + Vector3i(0, by, 0)] = cells[cell]
			cells.erase(cell)
	for cell: Vector3i in moved:
		var on_nape := cell.z == SHOULDER and cell.y >= NAPE_Y
		if not on_nape and not stands.has(cell) and not (cells.has(cell) and cells[cell][2] == Kind.BODY):
			cells[cell] = moved[cell]


## v1 voxel_wardrobe.gd fit(), as tools/art/wear.py _fit() has it: what is beside the trunk moves, and the arm's
## inner column is drawn out to it.
static func _move_arms(cells: Dictionary, by: Vector2i) -> void:
	if by == Vector2i.ZERO:
		return
	var moved := {}
	for cell: Vector3i in cells.keys():
		var entry: Array = cells[cell]
		var extra := by.x if cell.x < 0 else by.y
		if extra == 0 or cell.z >= SHOULDER or not _is_arm(entry[1]):
			continue
		var column := cell.x if cell.x >= 0 else -1 - cell.x
		for i in range(0 if cell.z >= BRIDGE and column == HALF else extra, extra + 1):
			# What is left inside the widened trunk joins the chest.
			var region: int = SkinContract.REGION_TORSO if column + i < HALF + extra else entry[1]
			moved[Vector3i(cell.x + (i if cell.x >= 0 else -i), cell.y, cell.z)] = [entry[0], region, entry[2]]
		cells.erase(cell)
	cells.merge(moved, true)


## Hair does not stand out through what is worn on the head: the rule of hats (hair_tuck.gd).
static func _hide_hair(cells: Dictionary, fills: Dictionary, tuck: Dictionary) -> void:
	var plates := {}
	for cell: Vector3i in fills:
		if cell.z >= HEAD_Z:
			plates[cell] = true
	if plates.is_empty():
		return
	var hair: Array[Vector3i] = []
	for cell: Vector3i in cells:
		if cells[cell][2] == Kind.HAIR:
			hair.append(cell)
	var held := func(cell: Vector3i) -> bool: return fills.has(cell) or cells.has(cell) and cells[cell][2] != Kind.HAIR
	for cell in HairTuck.hidden(hair, plates, tuck, held):
		cells.erase(cell)
