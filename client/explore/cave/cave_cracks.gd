extends RefCounted
## Where the cracks of walls about to give way run. They start only in such a wall, one for each
## stretch of it, and run on over the walls beside it, so where it ends cannot be told. All is
## read from what was seen: no crack lies on a wall nobody saw, nor asks what it is.
##
## A side of a wall that was drawn stays as it is for as long as the wall does: what is seen
## later can neither move a crack on it nor lay one over it. So where cracks lie depends on the
## way the character came.

const Field := preload("res://explore/cave/cave_field.gd")
const Look := preload("res://explore/cave/cave_look.gd")
const REACH := Look.CRACK_REACH
## As many as a wall can carry, and what stands for none: wall_skin.gdshaderinc crack_light().
const MOST := 4
## Steps between cells next to each other through the cracks of a row, so that none of up to
## 16 is met again within four cells.
const NEXT := Vector2i(1, 4)
## No two that start nearer to each other than this are the same [cells].
const ALIKE := 4.0

var _field: Field
## Sides of walls that face seen floor, each as {cell.x, cell.y, side}, the last of Field.BESIDE.
var _drawn: Dictionary[Vector3i, bool] = {}
## The cracks by the side they start in: see _chosen().
var _starts: Dictionary[Vector3i, Dictionary] = {}


func _init(field: Field) -> void:
	_field = field
	var known: Dictionary[Vector2i, bool] = {}
	for y in field.size.y:
		for x in field.size.x:
			if field.kind(Vector2i(x, y)) == Field.ROCK:
				known[Vector2i(x, y)] = true
	learn(known)


## The cracks over the wall in `cell`, those that start nearest first, as the shader takes them.
func over(cell: Vector2i) -> PackedFloat32Array:
	var found := PackedFloat32Array()
	for off: int in [0, -1, 1, -2, 2]:
		for side in 4:
			var crack: Dictionary = _starts.get(_beside(_side(cell, side), -off), {})
			if not crack.is_empty() and _drawn.has(_side(cell, side)) and found.size() < MOST \
					and -crack.left <= off and off <= crack.right:
				found.append(_packed(crack, side, off))
	found.resize(MOST)
	return found


## Lays the cracks of what became known: `cells` are those where something else stands than before.
## Returns the cells that lost a crack with the wall it started in.
func learn(cells: Dictionary[Vector2i, bool]) -> Dictionary[Vector2i, bool]:
	var fresh: Dictionary[Vector3i, bool] = {}
	var bared: Dictionary[Vector2i, bool] = {}
	for cell in cells:
		for side in 4:
			var own := _side(cell, side)
			_drawn.erase(own)
			fresh[own] = true
			fresh[_side(cell + Field.BESIDE[side], (side + 2) % 4)] = true
	for at: Vector3i in fresh.keys():
		if _drawn.has(at) and _faces_floor(at):
			fresh.erase(at)
			continue
		_drawn.erase(at)
		if _starts.has(at):
			var crack := _starts[at]
			_starts.erase(at)
			for off in range(-crack.left, crack.right + 1):
				var bare := _beside(at, off)
				bared[Vector2i(bare.x, bare.y)] = true
				_drawn.erase(bare)
				fresh[bare] = true
	var order: Array[Vector3i] = []
	order.assign(fresh.keys().filter(_faces_floor))
	order.sort_custom(func(one: Vector3i, other: Vector3i) -> bool: return hash(one) < hash(other))
	for at in order:
		if _may_start(at):
			_starts[at] = _chosen(at)
	for at in order:
		_drawn[at] = true
	return bared


func _faces_floor(at: Vector3i) -> bool:
	var cell := Vector2i(at.x, at.y)
	return _field.kind(cell) == Field.ROCK and _field.kind(cell + Field.BESIDE[at.z]) == Field.OPEN \
			and not _field.furnished.has(cell)


## Whether a wall is about to give way and no crack starts near it: none within reach, nor
## within a few cells more along the same stretch, not as many everywhere.
func _may_start(at: Vector3i) -> bool:
	if not _is_weak(at):
		return false
	for way: int in [-1, 1]:
		for off in range(1, REACH + 1 + posmod(hash(Vector3i(at.y, at.z, at.x)), 3)):
			var other := _beside(at, off * way)
			if _starts.has(other):
				return false
			if off >= REACH and not _is_weak(other):
				break
	return true


func _is_weak(at: Vector3i) -> bool:
	return _field.is_cracked(Vector2i(at.x, at.y))


## Which crack starts there: {row, column, mirrored, left, right}, the last two how many cells it
## runs on along the wall to both sides. It is at least half as long as the longest that fits.
func _chosen(at: Vector3i) -> Dictionary:
	var room := [_room(at, -1), _room(at, 1)]
	var fits: Array[Dictionary] = []
	var longest := 0
	var sheet := Look.cracks()
	for row: int in sheet.reaches.size():
		var ends := [int(sheet.reaches[row].left_metres), int(sheet.reaches[row].right_metres)]
		for mirrored: bool in [false, true]:
			var left: int = ends[int(mirrored)]
			var right: int = ends[int(not mirrored)]
			if left <= room[0] and right <= room[1]:
				fits.append({"row": row, "mirrored": mirrored, "left": left, "right": right})
				longest = maxi(longest, left + right)
	fits = fits.filter(func(crack: Dictionary) -> bool: return 2 * (crack.left + crack.right) >= longest)
	var crack := fits[posmod(hash(Vector3i(at.x, at.z, at.y)), fits.size())]
	var near: Array[Dictionary] = []
	near.assign(_starts.keys().filter(func(other: Vector3i) -> bool:
		return Vector2(at.x - other.x, at.y - other.y).length() < ALIKE).map(func(other: Vector3i) -> Dictionary: return _starts[other]))
	var across := int(sheet.across)
	var first := posmod(at.x * NEXT.x + at.y * NEXT.y + at.z * 2, across)
	for further in across:
		crack.column = (first + further) % across
		if not near.any(func(its: Dictionary) -> bool:
				return its.row == crack.row and its.mirrored == crack.mirrored and its.column == crack.column):
			break
	return crack


## Over how many walls a crack may run on `way` along one, up to REACH: as far as it is straight
## and was not drawn before. It may run into what nobody saw, or it would show that something is
## there, but not past it onto a wall that was seen: if none stands between, only its far end
## would be left there.
func _room(at: Vector3i, way: int) -> int:
	for off in range(1, REACH + 1):
		var other := _beside(at, off * way)
		var cell := Vector2i(other.x, other.y)
		if _drawn.has(other) or _field.kind(cell) == Field.OPEN or _field.furnished.has(cell) \
				or _field.kind(cell + Field.BESIDE[at.z]) in [Field.ROCK, Field.ENCLOSED]:
			return off - 1
		if not _faces_floor(other) and range(off + 1, REACH + 1).any(func(further: int) -> bool:
				return _faces_floor(_beside(at, further * way))):
			return off
	return REACH


static func _side(cell: Vector2i, side: int) -> Vector3i:
	return Vector3i(cell.x, cell.y, side)


## The same side of the wall `off` cells on, the way a crack is drawn from left to right.
static func _beside(at: Vector3i, off: int) -> Vector3i:
	var outward := Field.BESIDE[at.z]
	return at + Vector3i(-outward.y, outward.x, 0) * off


static func _packed(crack: Dictionary, side: int, off: int) -> float:
	return 1.0 + crack.column + (crack.row << 4) + (int(crack.mirrored) << 7) + (side << 8) + ((off + REACH) << 10)
