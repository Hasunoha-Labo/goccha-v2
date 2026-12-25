extends RefCounted
## Which part of a building's outside stands where: tools/art/exterior/plan.py in the game's language,
## with its numbers from the catalogue. That file is the reference and explains every rule; keep the
## functions here in its order. tests/plans.json holds lists that both must give.
##
## A placement is [part, at (Vector3i, voxels), quarter turns, storey, layer, own]; own is the entry of
## the look's "own" that chose it, or -1.

const CELL := 32
const HALF := 16
const SIDES: Array[Vector2i] = [Vector2i(0, 1), Vector2i(1, 0), Vector2i(0, -1), Vector2i(-1, 0)]
const ALONG: Array[Vector2i] = [Vector2i(1, 0), Vector2i(0, -1), Vector2i(-1, 0), Vector2i(0, 1)]
const SIDE_NAMES := ["south", "east", "north", "west"]
const ROUND: Array[Vector2i] = [Vector2i(-1, -1), Vector2i(-1, 0), Vector2i(0, -1), Vector2i(0, 0)]
const QUARTERS: Array[Vector2i] = [Vector2i(0, 0), Vector2i(0, 1), Vector2i(1, 0), Vector2i(1, 1)]

var _catalog: Dictionary
var _rules: Dictionary
var _storey: int
var _look: Dictionary
var _beside := {}
var _placed: Array[Array] = []
## Of the storey at hand.
var _k := 0
var _base := 0
var _heights: Array[int] = []
var _level := {}
var _half := {}
var _inside := {}
## [low, high, the opening it belongs to] of each box that is taken; see plan.py's Fit.
var _taken: Array[Array] = []
var _doors: Array[Door] = []
## What hangs at windows, and what is fixed to gables.
var _hung: Array[Array] = []
var _gables: Array[Array] = []
## The outer sides of the ground storey's cells whose straight wall has a door.
var _with_door := {}

const NOBODY := Vector4i(-1, -1, -1, -1)
const FAR_AWAY := 1000


## A door whose porch, sign and light are still to be placed.
class Door:
	var k: int
	var cells: Dictionary
	var openings: Dictionary
	var upper: Dictionary
	var edge: Vector3i
	var own: int
	var porch: Array = []
	var lights: Array[Array] = []

	## Whether the wall runs straight on for i cells.
	func straight(i: int) -> bool:
		var step := signi(i)
		var on := step
		while on != i + step:
			var cell := Vector2i(edge.x, edge.y) + ALONG[edge.z] * on
			if not cells.has(cell) or cells.has(cell + SIDES[edge.z]):
				return false
			on += step
		return true

	## The opening i cells along.
	func beyond(i: int) -> String:
		return openings.get(edge + Vector3i(ALONG[edge.z].x, ALONG[edge.z].y, 0) * i, "")


static func pick(seed: int, salt: int, count: int) -> int:
	var n := ((seed & 0xFFFFFFFF) * 73856093 ^ salt * 19349663) & 0xFFFFFFFF
	n = (n ^ (n >> 13)) * 1274126177 & 0xFFFFFFFF
	return ((n ^ (n >> 16)) >> 3) % count


## The placements of a building without refusals.
static func assemble(building: Dictionary, catalog: Dictionary) -> Array[Array]:
	var plan := new()
	plan._catalog = catalog
	plan._rules = catalog.rules
	plan._storey = int(catalog.storey)
	plan._look = building.get("look", {})
	for cell: Array in building.get("beside", []):
		plan._beside[Vector2i(int(cell[0]), int(cell[1]))] = true
	for cell: Vector2i in _sorted(plan._beside):
		plan._taken.append([Vector3i(CELL * cell.x, -FAR_AWAY, CELL * cell.y), Vector3i(CELL * (cell.x + 1), FAR_AWAY, CELL * (cell.y + 1)), NOBODY])
	var storeys: Array = building.storeys
	var cells: Array[Dictionary] = []
	var openings: Array[Dictionary] = []
	for k in storeys.size():
		cells.append(cells_of(storeys[k].rows))
		openings.append(plan._openings(cells[k]))
	for side in 4:
		for run in plan._runs(cells[0], side):
			if run.any(func(cell: Vector2i) -> bool: return openings[0].get(Vector3i(cell.x, cell.y, side)) == "door"):
				for cell: Vector2i in run:
					plan._with_door[Vector3i(cell.x, cell.y, side)] = true
	cells.append({})
	openings.append_array([{}, {}])
	var top := 0
	for k in storeys.size():
		plan._k = k
		plan._walls(cells[k], openings[k])
		if cells[k + 1].size() < cells[k].size():
			plan._roof(cells[k], cells[k + 1], openings[k + 1], openings[k + 2])
			top = k
		plan._openings_filled(cells[k], openings[k], openings[k + 1])
	for door in plan._doors:
		if not door.porch.is_empty() and plan._place([door.porch]).is_empty():
			door.porch = []
	# By itself the roof takes its light before the sign, and an opening its place before an ornament.
	plan._k = 0
	var lit: bool = plan._say("dormer_every") == "one"
	if lit:
		for layer: String in ["attic", "edge"]:
			for gable in plan._gables:
				if gable[0][4] == layer:
					plan._in_the_gable(gable[0], gable[1])
	for part in plan._hung:
		plan._place([part])
	var front := plan._front()
	if not lit:
		for gable in plan._gables:
			plan._place([[gable[0]]])
		plan._signs_of_the_building(cells[0])
	plan._k = top
	plan._on_the_roof(cells[top], openings[top], front, building.get("fires"))
	plan._k = 0
	if lit:
		plan._signs_of_the_building(cells[0])
	for door in plan._doors:
		if not plan._for_the_building(door):
			plan._place(plan._shared(door, "sign"))
		plan._place(plan._shared(door, "lantern"))
	plan._k = 0
	plan._all_round(cells[0])
	return plan._placed


## The first of several ways to place a thing in which nothing of it meets what stands already, an
## opening's free room or the building next door; nothing where there is none. The numbers of `free` are boxes
## in the axes of every part of a way that are to stay empty as well.
func _place(ways: Array, free: Array = []) -> Array:
	for way: Array in ways:
		var boxes: Array[Array] = []
		var fits := true
		for part: Array in way:
			for box in _boxes(free, part[1], part[2]):
				boxes.append([box[0], box[1], NOBODY])
				fits = fits and not _hit(box[0], box[1], _spot(part[1], part[2]))
			var name: String = part[0]
			var board := name.begins_with("sign_") and (name.ends_with("_board") or name.ends_with("_plate"))
			var mine := NOBODY if board else _spot(part[1], part[2])
			for box in _boxes(_catalog.taken.get(name, []), part[1], part[2]):
				boxes.append([box[0], box[1], NOBODY])
				if fits and _hit(box[0], box[1], mine):
					fits = false
			if not fits:
				break
		if fits:
			_placed.append_array(way)
			_taken.append_array(boxes)
			return way
	return []


## What belongs to a gable. An opening rises, by `most` at most, until a strip of wall is left between it and
## those below. It keeps the room before it free, and a hoist all the way from the ground.
func _in_the_gable(part: Array, most: int) -> void:
	if part[4] != "attic":
		_place([[part]])
		return
	var size := _size(part[0])
	var clear := int(_rules.clear)
	for up in most + 1:
		var here := part.duplicate()
		here[1] += Vector3i(0, up, 0)
		var foot: int = -here[1].y if "hoist" in part[0] else size[0].y
		var strip := _boxes([-size[1].x - HALF, size[0].y - HALF, 0, size[1].x + HALF, size[1].y, clear], here[1], here[2])[0]
		var before := _boxes([-size[1].x, foot, 0, size[1].x, size[1].y, clear], here[1], here[2])[0]
		var free := _taken.all(func(other: Array) -> bool:
			var box: Array = before if other[2] == NOBODY else strip
			var low: Vector3i = box[0].max(other[0])
			var high: Vector3i = box[1].min(other[1])
			return low.x >= high.x or low.y >= high.y or low.z >= high.z)
		if free:
			if not _place([[here]]).is_empty():
				_taken.append([before[0], before[1], NOBODY])
			return


## The least and the greatest corner of what a part fills.
func _size(name: String) -> Array[Vector3i]:
	var low := Vector3i.ONE * FAR_AWAY
	var high := -low
	for box in _boxes(_catalog.taken[name], Vector3i.ZERO, 0):
		low = low.min(box[0])
		high = high.max(box[1])
	return [low, high]


static func _spot(at: Vector3i, turns: int) -> Vector4i:
	return Vector4i(at.x, at.y, at.z, turns)


func _hit(low: Vector3i, high: Vector3i, mine: Vector4i) -> bool:
	for other in _taken:
		var from: Vector3i = other[0]
		var to: Vector3i = other[1]
		if (low.x < to.x and from.x < high.x and low.z < to.z and from.z < high.z and low.y < to.y and from.y < high.y
				and (other[2] == NOBODY or other[2] != mine)):
			return true
	return false


## The boxes of a part where it stands, as [low, high].
static func _boxes(numbers: Array, at: Vector3i, turns: int) -> Array[Array]:
	var found: Array[Array] = []
	for i in range(0, numbers.size(), 6):
		var low := Vector3i(numbers[i], numbers[i + 1], numbers[i + 2])
		var high := Vector3i(numbers[i + 3], numbers[i + 4], numbers[i + 5])
		for turn in turns:
			var from := low
			low = Vector3i(from.z, from.y, -high.x)
			high = Vector3i(high.z, high.y, -from.x)
		found.append([low + at, high + at])
	return found


## What a look says for a field at a place, or null where another choice hides it.
static func choice(catalog: Dictionary, look: Dictionary, field: String, storey := 0, own := -1) -> Variant:
	var about: Dictionary = catalog.look[field]
	var given: Dictionary = look.own[own] if own >= 0 else {}
	var value: Variant = given.get(field)
	if not given.has(field):
		value = look.get(field, about.default)
		if about.storeys:
			value = value[mini(storey, value.size() - 1)]
	for clash: Dictionary in catalog.clashes:
		if clash.hides == field and clash.when.keys().all(func(name: String) -> bool:
				return choice(catalog, look, name, storey, own) in clash.when[name]):
			return null
	return value


func _say(field: String, own := -1) -> Variant:
	return choice(_catalog, _look, field, _k, own)


func _own_of(edge: Vector3i) -> int:
	var any_side := -1
	var entries: Array = _look.get("own", [])
	for i in entries.size():
		var entry: Dictionary = entries[i]
		if entry.has("at") and int(entry.storey) == _k and int(entry.at[0]) == edge.x and int(entry.at[1]) == edge.y:
			if entry.get("side") == SIDE_NAMES[edge.z]:
				return i
			if not entry.has("side"):
				any_side = i
	return any_side


static func cells_of(rows: Array) -> Dictionary:
	var found := {}
	for z in rows.size():
		for x in str(rows[z]).length():
			if rows[z][x] != "_":
				found[Vector2i(x, z)] = rows[z][x]
	return found


static func _sorted(cells: Dictionary) -> Array:
	var keys := cells.keys()
	keys.sort()
	return keys


## The outer sides as Vector3i(x, z, side), in order.
static func _edges(cells: Dictionary) -> Array[Vector3i]:
	var found: Array[Vector3i] = []
	for cell: Vector2i in _sorted(cells):
		for side in 4:
			if not cells.has(cell + SIDES[side]):
				found.append(Vector3i(cell.x, cell.y, side))
	return found


## The windows and doors: a mark opens every outer side of its cell, but no door leads into the building next door.
func _openings(cells: Dictionary) -> Dictionary:
	var found := {}
	for edge in _edges(cells):
		var cell := Vector2i(edge.x, edge.y)
		if cells[cell] == "w":
			found[edge] = "window"
		elif cells[cell] == "d" and not _beside.has(cell + SIDES[edge.z]):
			found[edge] = "door"
	return found


func _put(part: String, x: int, y: int, z: int, turns: int, layer: String, own := -1) -> void:
	_placed.append([part, Vector3i(x, y, z), turns, _k, layer, own])


static func _middle(cell: Vector2i, side: int) -> Vector2i:
	return cell * CELL + Vector2i(16, 16) + SIDES[side] * 16


func _walls(cells: Dictionary, openings: Dictionary) -> void:
	var y := _k * _storey
	var wall := "wall_%s" % _say("walls")
	# A pattern that goes on over several cells counts them along the side, to the right seen from outside.
	var over := int(_catalog.runs.get(_say("walls"), 0))
	var corner := "corner_%s" % _say("corner")
	var course := "feet_%s" % _say("foot") if _k == 0 else "bands_%s" % _say("band")
	var spacing: String = _say("posts")
	var seams := {}
	for edge in _edges(cells):
		var cell := Vector2i(edge.x, edge.y)
		var side := edge.z
		var along := ALONG[side]
		var middle := _middle(cell, side)
		var ends: Array[bool] = []
		for i: int in [-1, 1]:
			ends.append(not cells.has(cell + along * i) or cells.has(cell + along * i + SIDES[side]))
		var opening: String = openings.get(edge, "")
		var kind := "plain"
		if opening == "window":
			kind = _say("windows", _own_of(edge))
		elif opening == "door":
			kind = "door"
		elif ends[0] != ends[1] and over == 0:
			kind = "near_left" if ends[0] else "near_right"
		var run_ := "" if over == 0 else "_%d" % posmod(floori((middle.x * along.x + middle.y * along.y - CELL / 2) / float(CELL)), over)
		_put("%s%s_%s" % [wall, run_, kind], middle.x, y, middle.y, side, "wall")
		if opening != "door":
			_put(course + "_bay", middle.x, y, middle.y, side, "trim")
		for end in 2:
			if not ends[end]:
				var vertex := middle + along * (32 * end - 16)
				var run := vertex.x if along.x != 0 else vertex.y
				var key := Vector3i(vertex.x, vertex.y, side)
				seams[key] = seams.get(key, false) or opening == "door" or run / CELL % 2 == 0
	for key: Vector3i in seams:
		var side := ALONG[key.z]
		var run := "" if over == 0 else "_%d" % posmod(floori((key.x * side.x + key.y * side.y - CELL) / float(CELL)), over)
		_put("%s%s_seam" % [wall, run], key.x, y, key.y, key.z, "wall")
		_put(course + "_seam", key.x, y, key.y, key.z, "trim")
		if spacing == "every" or (spacing == "other" and seams[key]):
			_put(corner + "_post", key.x, y, key.y, key.z, "trim")
	var vertices := {}
	for cell: Vector2i in cells:
		for quarter in QUARTERS:
			vertices[cell + quarter] = true
	for vertex: Vector2i in vertices:
		var inside: Array[bool] = []
		for step: Vector2i in [Vector2i(-1, -1), Vector2i(-1, 0), Vector2i(0, 0), Vector2i(0, -1)]:
			inside.append(cells.has(vertex + step))
		if inside[0] == inside[2] and inside[1] == inside[3] and inside[0] != inside[1]:
			# Two cells that touch at a corner only: each has the other's before its walls.
			var out := int(_rules.corner_out)
			var middle := Vector3i(CELL * vertex.x, y, CELL * vertex.y)
			_taken.append([middle - Vector3i(out, 0, out), middle + Vector3i(out, _storey, out), NOBODY])
		for turn in 4:
			var here := inside[turn]
			var after := inside[(turn + 1) % 4]
			var far := inside[(turn + 2) % 4]
			var before := inside[(turn + 3) % 4]
			var part := ""
			var turns := turn
			if here and not before and not after:
				part = "_outer"
			elif not here and before and after and far:
				part = "_nook"
				turns = (turn + 2) % 4
			if part != "":
				_put(corner + part, CELL * vertex.x, y, CELL * vertex.y, turns, "trim")
				_put(course + part, CELL * vertex.x, y, CELL * vertex.y, turns, "trim")


func _openings_filled(cells: Dictionary, openings: Dictionary, upper: Dictionary) -> void:
	for edge in _edges(cells):
		if openings.has(edge):
			_opening(cells, openings, upper, edge)


func _opening(cells: Dictionary, openings: Dictionary, upper: Dictionary, edge: Vector3i) -> void:
	var cell := Vector2i(edge.x, edge.y)
	var side := edge.z
	var door := Door.new()
	door.k = _k
	door.cells = cells
	door.openings = openings
	door.upper = upper
	door.edge = edge
	door.own = _own_of(edge)
	var own := door.own
	var window: bool = openings[edge] == "window"
	var hole: String = _say("windows", own) if window else "door"
	var frame := _part(door, "frame_%s_%s" % [_say("frame" if window else "door_frame", own), hole], "trim")
	_placed.append(frame)
	_placed.append(_part(door, "panes_%s_%s" % [_say("panes", own), hole] if window else "door_%s" % _say("door", own), "trim"))
	if _beside.has(cell + SIDES[side]):
		return
	for box in _boxes(_catalog.free[hole] + _catalog.taken.get(frame[0], []), frame[1], side):
		_taken.append([box[0], box[1], _spot(frame[1], side)])
	if window:
		for field: String in ["shutters", "sill"]:
			if _say(field, own) != null:
				_hung.append([_part(door, "%s_%s_%s" % [field, _say(field, own), hole], "extra")])
		return
	var window_near := false
	for i: int in [-1, 1]:
		var on := cell + ALONG[side] * i + SIDES[side]
		var other := Vector3i(on.x, on.y, posmod(side - i, 4))
		if openings.get(other, "") == "door" and other < edge:
			return
		window_near = window_near or openings.get(other, "") == "window"
	if _k == 0 and _say("doorstep", own) != null:
		_placed.append(_part(door, "doorstep_%s" % _say("doorstep", own), "extra"))
	_doors.append(door)
	var level := [1, -1].any(func(i: int) -> bool: return door.straight(i) and door.beyond(i) != "door")
	if _say("porch", own) != null and not window_near and (level or not _bracket(door)):
		door.porch = [_part(door, "porch_%s%s" % [_say("porch", own), "_high" if _k > 0 else ""], "extra")]
	if _say("lantern", own) != null:
		var way: int = -_ways(door)[0]
		for i: int in [way, -way]:
			for off: int in _rules.lanterns:
				if off == int(_rules.lanterns[0]) or door.straight(i):
					door.lights.append([_part(door, "lantern_%s" % _say("lantern", own), "extra", i * off)])


## A placement at a door or a window, so far along the wall and up.
func _part(door: Door, name: String, layer: String, along := 0, up := 0) -> Array:
	var side := door.edge.z
	var spot := _middle(Vector2i(door.edge.x, door.edge.y), side) + ALONG[side] * along
	return [name, Vector3i(spot.x, door.k * _storey + up, spot.y), side, door.k, layer, door.own]


## The sides of a door for its sign: where the wall runs straight on, the right one first.
func _ways(door: Door) -> Array:
	var level := [1, -1].filter(func(i: int) -> bool: return door.straight(i) and door.beyond(i) != "door")
	return [1, -1] if level.is_empty() else level


func _bracket(door: Door) -> bool:
	if choice(_catalog, _look, "sign", door.k, door.own) == null:
		return false
	return choice(_catalog, _look, "sign_hang", door.k, door.own) == "bracket" or door.upper.get(door.edge, "") == "door"


## The ways to hang the sign of a door.
func _sign(door: Door) -> Array[Array]:
	var found: Array[Array] = []
	var shown: Variant = choice(_catalog, _look, "sign", door.k, door.own)
	if shown == null:
		return found
	var ways := _ways(door)
	var beside: bool = door.straight(ways[0]) and door.beyond(ways[0]) != "door"
	var off := int(_rules.sign_beside if beside else _rules.sign_close)
	if not _bracket(door):
		var steps := [0]
		for far in range(1, int(_rules.sign_far) + 1):
			steps.append_array([far, -far])
		for i: int in steps:
			if i == 0 or (door.straight(i) and door.beyond(i) != "door"):
				var size := _board(door.cells, door.edge + Vector3i(ALONG[door.edge.z].x, ALONG[door.edge.z].y, 0) * i)
				for arms: String in ["arms", "arms_high"]:
					found.append([_part(door, "sign_%s_%s" % [shown, size], "top", CELL * i), _part(door, "%s_%s" % [arms, size], "top", CELL * i)])
	for way: int in ways:
		found.append([_part(door, "sign_%s" % shown, "extra", off * way, int(_rules.sign_up))])
	return found


## Whether somebody chose one of these for this door.
func _asks(door: Door, fields: Array) -> bool:
	return door.own >= 0 and fields.any(func(field: String) -> bool: return _look.own[door.own].has(field))


## Whether the door has no sign of its own, but may carry the building's.
func _for_the_building(door: Door) -> bool:
	return _say("sign_hang") == "ends" and not _asks(door, ["sign", "sign_hang"])


## The ways to hang the one sign or light of the doors that share it: those of one cell round a corner of
## the building, the first of them first. None where another of them has it.
func _shared(door: Door, field: String) -> Array[Array]:
	var alone := func(one: Door) -> bool: return _asks(one, [field, field + "_hang"]) and _look.own[one.own].has("side")
	var shares: Array[Door] = [door]
	if not alone.call(door):
		var cell := _doors.filter(func(one: Door) -> bool:
			return one.k == door.k and one.edge.x == door.edge.x and one.edge.y == door.edge.y and not alone.call(one))
		var first: Array[Door] = []
		for one: Door in cell:
			if not first.any(func(other: Door) -> bool: return (one.edge.z - other.edge.z) % 2 != 0):
				first.append(one)
		if door not in first:
			return []
		for one: Door in cell:
			if one not in first:
				for other in first:
					if (one.edge.z - other.edge.z) % 2 != 0:
						if other == door:
							shares.append(one)
						break
	var ways: Array[Array] = []
	for one in shares:
		ways.append_array(_sign(one) if field == "sign" else one.lights)
	return ways


## The side of the way in: the first side with a door that carries a sign, else with any.
func _front() -> int:
	var side := 8
	for door in _doors:
		if door.k == 0:
			side = mini(side, door.edge.z + (0 if choice(_catalog, _look, "sign", 0, door.own) != null else 4))
	return side % 4


## One sign at the way in, and one on a bracket behind the building for whoever may enter there.
func _signs_of_the_building(cells: Dictionary) -> void:
	var order: Array[Array] = []
	for side in 4:
		for run in _runs(cells, side):
			for i in run.size():
				for n in _doors.size():
					if _doors[n].k == 0 and _doors[n].edge == Vector3i(run[i].x, run[i].y, side):
						order.append([side, absi(2 * i + 1 - run.size()), run[i].x, run[i].y, n])
	order.sort_custom(_less)
	var hung := -1
	for key in order:
		var door := _doors[key[-1]]
		if choice(_catalog, _look, "sign", 0, door.own) == null:
			continue
		if not _for_the_building(door):
			if hung < 0:
				return  # Somebody chose the sign of the way in.
		elif hung < 0 or door.edge.z == (hung + 2) % 4:
			var ways := _shared(door, "sign")
			if hung >= 0:  # On a bracket: a board, which has arms, would show its back over the roof.
				ways = ways.filter(func(parts: Array) -> bool: return parts.size() == 1)
			var way := _place(ways)
			if not way.is_empty():
				if hung >= 0:
					return
				hung = way[0][2]


## Whether one list of whole numbers comes before another of the same length.
static func _less(a: Array, b: Array) -> bool:
	for i in a.size():
		if a[i] != b[i]:
			return a[i] < b[i]
	return false


## The straight stretches of outer wall that face a side, the longest first, each from one end to the other.
func _runs(cells: Dictionary, side: int) -> Array[Array]:
	var ours := {}
	for edge in _edges(cells):
		if edge.z == side:
			ours[Vector2i(edge.x, edge.y)] = true
	var along := ALONG[side].abs()
	var runs: Array[Array] = []
	for cell: Vector2i in _sorted(ours):
		if not ours.has(cell - along):
			var run: Array[Vector2i] = [cell]
			while ours.has(run[-1] + along):
				run.append(run[-1] + along)
			runs.append(run)
	runs.sort_custom(func(a: Array, b: Array) -> bool: return a.size() > b.size() or (a.size() == b.size() and a[0] < b[0]))
	return runs


static func _board(cells: Dictionary, edge: Vector3i) -> String:
	for i: int in [-1, 1]:
		if cells.has(Vector2i(edge.x, edge.y) + ALONG[edge.z] * i + SIDES[edge.z]):
			return "plate"
	return "board"


## For "round": the sign on every side without a door.
func _all_round(cells: Dictionary) -> void:
	var sign: Variant = _say("sign")
	if sign == null or _say("sign_hang") != "round":
		return
	for side in 4:
		if _doors.any(func(door: Door) -> bool: return door.k == 0 and door.edge.z == side):
			continue
		var ways: Array[Array] = []
		for run in _runs(cells, side):
			var half := run.size() / 2
			var order := range(run.size())
			order.sort_custom(func(a: int, b: int) -> bool: return absi(a - half) < absi(b - half) or (absi(a - half) == absi(b - half) and a < b))
			for i: int in order:
				var cell: Vector2i = run[i]
				var middle := _middle(cell, side)
				var size := _board(cells, Vector3i(cell.x, cell.y, side)) if run.size() > 1 else "plate"
				for arms: String in ["arms", "arms_high"]:
					var way: Array = []
					for part: String in ["sign_%s_%s" % [sign, size], "%s_%s" % [arms, size]]:
						way.append([part, Vector3i(middle.x, 0, middle.y), side, 0, "top", -1])
					ways.append(way)
		_place(ways)


# --- the roof ------------------------------------------------------------------------------------


func _heights_of(rises: Array) -> Array[int]:
	var found: Array[int] = [0]
	for i in 2 * int(_rules.largest):
		found.append(found[-1] + int(_rules.far[1] if i >= int(_rules.far[0]) else rises[mini(i, rises.size() - 1)]))
	return found


func _rise(low: int) -> int:
	return _heights[low + 1] - _heights[low]


## Rectangles that no larger one contains, as [x0, z0, x1, z1] in order.
static func _rectangles(cells: Dictionary) -> Array[Array]:
	var found := {}
	for cell: Vector2i in cells:
		var right := 1 << 20
		var z := cell.y
		while cells.has(Vector2i(cell.x, z)):
			var run := cell.x
			while cells.has(Vector2i(run, z)) and run < right:
				run += 1
			right = mini(right, run)
			z += 1
			found[[cell.x, cell.y, right, z]] = true
	var kept: Array[Array] = []
	for a: Array in found:
		if not found.keys().any(func(b: Array) -> bool: return b != a and _within(a, b)):
			kept.append(a)
	return kept


## Whether the roof round the next storey is no wider than a cell.
static func _skirts(bare: Dictionary, above: Dictionary) -> bool:
	for cell: Vector2i in bare:
		var near := false
		for z in range(-1, 2):
			for x in range(-1, 2):
				near = near or above.has(cell + Vector2i(x, z))
		if not near:
			return false
	return not above.is_empty()


static func _within(a: Array, b: Array) -> bool:
	return b[0] <= a[0] and b[1] <= a[1] and b[2] >= a[2] and b[3] >= a[3]


static func _meet(a: Array, b: Array) -> bool:
	return a[0] < b[2] and b[0] < a[2] and a[1] < b[3] and b[1] < a[3]


func _levels(bare: Dictionary, above: Dictionary, upper: Dictionary, form: String) -> void:
	_half = {}
	_inside = {}
	_level = {}
	for cell: Vector2i in bare:
		for quarter in QUARTERS:
			_half[cell * 2 + quarter] = true
	_inside = _half.duplicate()
	for cell: Vector2i in above:
		for quarter in QUARTERS:
			_inside[cell * 2 + quarter] = true
	for tile: Vector2i in _half:
		for quarter in QUARTERS:
			_level[tile + quarter] = 0
	if form == "hip":
		_hip()
	else:
		var wings := _rectangles(bare)
		for wing in wings:
			_wing(wing, wings, bare, above, form)
	var caps := {}
	var beside := {}
	for edge in _edges(above):
		if bare.has(Vector2i(edge.x, edge.y) + SIDES[edge.z]):
			beside[edge] = _room_below(edge, upper)
	for edge: Vector3i in beside:
		var room: int = beside[edge]
		for way: int in [1, -1]:
			var on := edge
			while beside.has(on):
				room = mini(room, beside[on])
				on += Vector3i(ALONG[edge.z].x, ALONG[edge.z].y, 0) * way
		var cap := _highest(room)
		_cap(caps, _before(edge, 0), cap)
		# Halfway to the next level it is below the edge of the roof above, so it climbs only if it stays under.
		_cap(caps, _before(edge, 1), cap + int(_heights[cap] + _heights[cap + 1] <= 2 * int(_rules.below_eaves)))
	for edge: Vector3i in upper:
		if beside.has(edge):
			_cap(caps, _before(edge, 1), _highest(beside[edge]))
	var top := 0
	for point: Vector2i in _level:
		_level[point] = mini(mini(_level[point], _heights.size() - 1), caps.get(point, _heights.size()))
		top = maxi(top, _level[point])
	for low in top:
		for point: Vector2i in _level.keys().filter(func(p: Vector2i) -> bool: return _level[p] == low):
			for step in ROUND:
				if _half.has(point + step):
					for quarter in QUARTERS:
						_level[point + step + quarter] = mini(_level[point + step + quarter], low + 1)


## The highest level within `room`.
func _highest(room: int) -> int:
	var cap := 0
	while cap + 1 < _heights.size() and _heights[cap + 1] <= room:
		cap += 1
	return cap


## No point of these may lie higher than this level.
static func _cap(caps: Dictionary, points: Array[Vector2i], cap: int) -> void:
	for point in points:
		caps[point] = mini(caps.get(point, cap), cap)


## The lattice points along a side of a cell, so many half cells before it.
static func _before(edge: Vector3i, out: int) -> Array[Vector2i]:
	var middle := Vector2i(edge.x, edge.y) * 2 + Vector2i.ONE + SIDES[edge.z] * (1 + out)
	var found: Array[Vector2i] = []
	for step in range(-1 - out, 2 + out):
		found.append(middle + ALONG[edge.z] * step)
	return found


## How high the roof may rise before a side of the next storey.
func _room_below(edge: Vector3i, openings: Dictionary) -> int:
	if not openings.has(edge):
		return int(_rules.below_wall)
	if openings[edge] == "door":
		return int(_rules.room_below.door)
	_k += 1
	var hole: String = _say("windows", _own_of(edge))
	_k -= 1
	return int(_rules.room_below[hole])


func _hip() -> void:
	var front := {}
	for point: Vector2i in _level:
		for step in ROUND:
			if not _inside.has(point + step):
				front[point] = true
	var seen := front.duplicate()
	var depth := 0
	while not front.is_empty():
		depth += 1
		var next := {}
		for point: Vector2i in front:
			for i: int in [-1, 0, 1]:
				for j: int in [-1, 0, 1]:
					var on := point + Vector2i(i, j)
					if _level.has(on) and not seen.has(on):
						seen[on] = true
						next[on] = true
						_level[on] = depth
		front = next


func _wing(wing: Array, wings: Array[Array], bare: Dictionary, above: Dictionary, form: String) -> void:
	var low := Vector2i(wing[0], wing[1])
	var high := Vector2i(wing[2], wing[3])
	var size := high - low
	var flat: bool = size.x > size.y or (size.x == size.y and not _deep())
	# West, east, north, south.
	var kinds: Array[String] = []
	for line: Array in [
		[low + Vector2i(-1, 0), Vector2i(0, 1), size.y], [Vector2i(high.x, low.y), Vector2i(0, 1), size.y],
		[low + Vector2i(0, -1), Vector2i(1, 0), size.x], [Vector2i(low.x, high.y), Vector2i(1, 0), size.x]]:
		var walls := 0
		var open := 0
		for i: int in line[2]:
			var cell: Vector2i = line[0] + line[1] * i
			if above.has(cell):
				walls += 1
			elif not bare.has(cell):
				open += 1
		kinds.append("open" if open == line[2] else "wall" if walls == line[2] else "mixed")
	var eaves := kinds.slice(2, 4) if flat else kinds.slice(0, 2)
	var ends := kinds.slice(0, 2) if flat else kinds.slice(2, 4)
	var width := mini(size.x, size.y)
	var tips := [[low.x, low.y, low.x + 1, high.y], [high.x - 1, low.y, high.x, high.y]]
	if not flat:
		tips = [[low.x, low.y, high.x, low.y + 1], [low.x, high.y - 1, high.x, high.y]]
	for end in 2:
		for other in wings:
			var wide := mini(other[2] - other[0], other[3] - other[1])
			if other != wing and wide >= width and (_within(tips[end], other) or (width == 1 and wide > 1 and _meet(wing, other))):
				ends[end] = "mixed"
	for x in range(2 * low.x, 2 * high.x + 1):
		for z in range(2 * low.y, 2 * high.y + 1):
			var u: Array[int] = [x - 2 * low.x, 2 * high.x - x]
			var v: Array[int] = [z - 2 * low.y, 2 * high.y - z]
			var across := v if flat else u
			var along := u if flat else v
			var reach := -1
			for i in 2:
				if eaves[i] != "wall":
					reach = across[i] if reach < 0 else mini(reach, across[i])
			for i in 2:
				var far := -1
				if ends[i] == "mixed" or (ends[i] == "open" and reach < 0):
					far = along[i]
				elif ends[i] == "open" and form == "half_hip":
					far = along[i] + int(_rules.hipped_from)
				if far >= 0:
					reach = far if reach < 0 else mini(reach, far)
			var point := Vector2i(x, z)
			_level[point] = maxi(_level[point], maxi(reach, 0))


func _roof(cells: Dictionary, above: Dictionary, upper: Dictionary, over: Dictionary) -> void:
	var cover: String = _say("cover")
	var slope: String = _say("slope")
	var form: String = _say("form")
	var spire: Variant = _say("spire")
	if spire != null and _k > 0 and above.is_empty() and cells.size() <= int(_rules.spire_cells):
		slope = spire
		form = "hip"
	var bare := {}
	for cell: Vector2i in cells:
		if not above.has(cell):
			bare[cell] = true
	var rises: Array = _rules.slopes[slope]
	if _skirts(bare, above):
		rises = _rules.skirt
		form = "hip"
	_heights = _heights_of(rises)
	_levels(bare, above, upper, form)
	_base = (_k + 1) * _storey
	var bared := _rim()
	var tiles := {}
	for tile: Vector2i in _half:
		var corners: Array[int] = [_level[tile + Vector2i(0, 1)], _level[tile + Vector2i(1, 1)], _level[tile + Vector2i(1, 0)], _level[tile]]
		var low: int = corners.min()
		var up: Array[int] = []
		for corner in corners:
			up.append(corner - low)
		var kind := "slope"
		var turns := 0
		match up.reduce(func(sum: int, n: int) -> int: return sum + n):
			0:
				kind = "flat"
			1:
				kind = "hip"
				turns = (up.find(1) + 1) % 4
			3:
				kind = "valley"
				turns = (up.find(0) + 3) % 4
			_:
				if up[0] == up[2]:
					kind = "saddle"
					turns = 0 if up[1] == 1 else 1
				else:
					while up[turns] == 1 or up[(turns + 1) % 4] == 1:
						turns += 1
		tiles[tile] = [kind, turns, low]
	for tile: Vector2i in tiles:
		var kind: String = tiles[tile][0]
		var turns: int = tiles[tile][1]
		var low: int = tiles[tile][2]
		var name := "%s_%s_%d" % [cover, kind, _rise(low)]
		if kind == "flat":
			var onward := _onward(tile, tiles)
			name = cover + ("_hip_0" if onward.x == 1 else "_flat")
			turns = onward.y
		_put(name + ("_open" if bared.has(tile) else ""), HALF * tile.x + 8, _base + _heights[low], HALF * tile.y + 8, turns, "roof")
	var before := {}
	for edge: Vector3i in upper.keys() + over.keys():
		for out in 2:
			for point in _before(edge, out):
				before[point] = true
	for point: Vector2i in _level:
		for turns in 2:
			var step := Vector2i(1 - turns, turns)
			var off := Vector2i(step.y, step.x)
			var here: int = _level[point]
			if here == 0 or _level.get(point + step, -1) != here or not _half.has(point) or not _half.has(point - off):
				continue
			var falls := true
			for side: Vector2i in [point - off, point + step - off, point + off, point + step + off]:
				falls = falls and _level[side] < here
			if falls:
				var ridge: String = "cap" if before.has(point) or before.has(point + step) else _say("ridge")
				_put("ridge_%s" % ridge, HALF * point.x + 8 * step.x, _base + _heights[here], HALF * point.y + 8 * step.y, turns, "edge")


## The way the courses of a level piece run on: with the nearest slope that falls away from it, or to the
## nearest edge of the roof, else with the nearest slope that falls towards it. Between two such slopes as
## near as each other it is a corner (x = 1), and carries the line of the hip on.
func _onward(tile: Vector2i, tiles: Dictionary) -> Vector2i:
	var near: Array[int] = []
	var found := 0
	var least := 1 << 20
	for side in 4:
		var at := tile
		var far := 0
		while tiles.has(at) and tiles[at][0] == "flat":
			at += SIDES[side]
			far += 1
		var edge := not _inside.has(at)
		var slope: bool = tiles.has(at) and tiles[at][0] == "slope"
		if edge or slope and tiles[at][1] == side:
			if far < least:
				least = far
				found = side
				near.clear()
			if far == least:
				near.append(side)
		elif slope and tiles[at][1] == (side + 2) % 4 and far + 1000 < least:
			least = far + 1000
			found = tiles[at][1]
	if near.size() == 2 and (near[1] - near[0]) % 2 == 1:
		return Vector2i(1, 3 if near[0] == 0 and near[1] == 3 else near[0])
	return Vector2i(0, found)


## Where dormers in a row that somebody asked for may stand on a side, as lattice points of its eaves.
func _dormer_spots(cells: Dictionary, side: int, every: String, place: int) -> Array[Array]:
	var along := ALONG[side].abs()
	var step := 2 if every == "two" else 3
	var ways: Array[Array] = []
	for edge in _edges(cells):
		if edge.z == side and (edge.x if along.x != 0 else edge.y) % step == place % step:
			ways.append([Vector2i(edge.x, edge.y) * 2 + Vector2i.ONE + SIDES[side]])
	return ways


## Where dormers that come by themselves may stand on a side, the best way first and the longest wall first: two
## on a wall that is long enough for two rooms, else one. Each is on the line of an opening below, rather not over
## a door, the nearest to the middle of its share of the wall; one alone may also be halfway between two openings.
func _dormer_ways(cells: Dictionary, openings: Dictionary, side: int) -> Array[Array]:
	var along := ALONG[side].abs()
	var ways: Array[Array] = []
	for run in _runs(cells, side):
		var at: Array[int] = []
		var doors: Array[int] = []
		for i in run.size():
			var opening: String = openings.get(Vector3i(run[i].x, run[i].y, side), "")
			if opening != "":
				at.append(2 * i + 1)
			if opening == "door":
				doors.append(2 * i + 1)
		# The middle is given twice as far along.
		var ranked := func(lines: Array, middle: int, out: int) -> Array:
			var keys: Array[Array] = []
			for n: int in lines:
				keys.append([int(doors.any(func(door: int) -> bool: return absi(n - door) < 2)), absi(2 * n - middle), int(n not in at), out * n])
			keys.sort_custom(_less)
			return keys.map(func(key: Array) -> int: return out * int(key[3]))
		var long := run.size()
		var found: Array[Array] = []
		if long >= int(_rules.apart):
			var near: Array = ranked.call(at.filter(func(n: int) -> bool: return n < long), long, 1)
			var far: Array = ranked.call(at.filter(func(n: int) -> bool: return n > long), 3 * long, -1)
			var pairs: Array[Array] = []
			for i in near.size():
				for j in far.size():
					if far[j] - near[i] >= int(_rules.apart):
						pairs.append([i + j, i, near[i], far[j]])
			pairs.sort_custom(_less)
			for pair in pairs:
				found.append([pair[2], pair[3]])
		var lines := at.duplicate()
		for i in range(1, at.size()):
			lines.append((at[i - 1] + at[i]) / 2)
		if at.is_empty():
			lines.append(long)
		for n: int in ranked.call(lines, 2 * long, 1):
			found.append([n])
		for way in found:
			ways.append(way.map(func(n: int) -> Vector2i: return run[0] * 2 + along * n + Vector2i.ONE - along + SIDES[side]))
	return ways


## Whether the hoist is to hang where the door is.
func _goods() -> bool:
	return _say("attic") == "hoist" and _say("hoists") == "door"


## Whether the ridge of a roof as wide as deep runs from north to south: as the look says, but the gable with the
## hoist stands over the door.
func _deep() -> bool:
	if _goods() and not _with_door.is_empty():
		return _with_door.keys().map(func(edge: Vector3i) -> int: return edge.z).min() % 2 == 0
	return _say("ridge_way") == "deep"


## Whether the slope from a point of the eaves climbs to a ridge that runs along behind it, not to its end.
func _under_a_ridge(spot: Vector2i, side: int) -> bool:
	while _level.get(spot - SIDES[side], 0) > _level[spot]:
		spot -= SIDES[side]
	return _level.get(spot - SIDES[side], 0) < _level[spot] and _level[spot] in [_level.get(spot + ALONG[side], -1), _level.get(spot - ALONG[side], -1)]


## Dormers, chimneys and the crest of the topmost roof. A crest makes room for chimneys that come by themselves.
## Where `fires` is told each has its chimney on the ridge right above, and all else makes room for them.
func _on_the_roof(cells: Dictionary, openings: Dictionary, front: int, fires: Variant) -> void:
	var place := int(_say("place"))
	var points := _sorted(_level)
	var peak: int = _level.values().max()
	var peaks := points.filter(func(p: Vector2i) -> bool: return _level[p] == peak)
	var top := _base + _heights[peak]
	var over := _over_fires(fires, top) if fires != null else ([] as Array[Vector2i])
	var dormer: Variant = _say("dormer")
	var dormers: Array[Vector3i] = []
	if dormer != null and _rise(0) == _rise(1) and _rules.dormer_rises.has(float(_rise(0))):
		var name := "dormer_%s_%d" % [dormer, _rise(0)]
		var every: String = _say("dormer_every")
		var size := _size(name)
		var free := [-size[1].x, HALF / 2, 0, size[1].x, size[1].y, int(_rules.clear)] if every == "one" else []
		var deep := maxi(3, ceili(-size[0].z / float(HALF)))
		for side in 4:
			for way in _dormer_ways(cells, openings, side) if every == "one" else _dormer_spots(cells, side, every, place):
				var clear := true
				for spot: Vector2i in way:
					var valley := false
					for depth in deep + 1:
						for i in range(-3, 4):
							var level: int = _level.get(spot - SIDES[side] * depth + ALONG[side] * i, -1)
							if absi(i) == 3:
								valley = valley or level > depth
							else:
								clear = clear and level == depth
					# By itself none stands in a valley, nor before the end of a ridge.
					if clear and every == "one":
						clear = not valley and (_under_a_ridge(spot, side) if peaks.size() > 1 else (side - front) % 2 == 0)
				var stands := way.map(func(spot: Vector2i) -> Vector3i: return Vector3i(spot.x, spot.y, side))
				if not clear or over.any(func(spot: Vector2i) -> bool: return _in_line(spot, stands) > 0):
					continue
				var parts := way.map(func(spot: Vector2i) -> Array: return [name, Vector3i(HALF * spot.x, _base, HALF * spot.y), side, _k, "top", -1])
				if not _place([parts], free).is_empty():
					for spot: Vector2i in way:
						dormers.append(Vector3i(spot.x, spot.y, side))
					if every == "one":
						break
	if fires != null:  # They say how many chimneys there are and where, and not the look.
		_crown(peaks, top, over)
		return
	var fit: bool = _say("stacks") is String
	var crest: Array[Vector2i] = []
	if not fit:
		crest = _crown(peaks, top, [])
	var chimneys := _chimneys(points, peaks, top, crest, dormers)
	if fit:
		_crown(peaks, top, chimneys)


## The crest on the peak that is the furthest from every chimney, a cell away at least.
func _crown(peaks: Array, top: int, chimneys: Array[Vector2i]) -> Array[Vector2i]:
	if _say("crest") == null:
		return []
	var order: Array[Array] = []
	for spot: Vector2i in peaks:
		var near := FAR_AWAY
		for chimney in chimneys:
			near = mini(near, _apart(spot, chimney))
		if near > 1:
			order.append([-near, spot.x, spot.y])
	order.sort_custom(_less)
	for key in order:
		var at := Vector3i(HALF * int(key[1]), top + int(_rules.crest_up), HALF * int(key[2]))
		if not _place([[["crest_%s" % _say("crest"), at, 0, _k, "top", -1]]]).is_empty():
			return [Vector2i(key[1], key[2])]
	return []


## The chimneys over these fires, each on the ridge, over its cell and there best over the middle.
func _over_fires(fires: Array, top: int) -> Array[Vector2i]:
	var taken: Array[Vector2i] = []
	for i in fires.size():
		var middle := Vector2i(int(fires[i][0]), int(fires[i][1])) * 2 + Vector2i.ONE
		var order: Array[Array] = []
		for x in range(-1, 2):
			for z in range(-1, 2):
				var spot := middle + Vector2i(x, z)
				if _level.get(spot, 0) and ROUND.all(func(step: Vector2i) -> bool: return _half.has(spot + step)) and _off_the_ridge(spot) == 0:
					order.append([absi(x) + absi(z), spot.x, spot.y])
		order.sort_custom(_less)
		for key in order:
			if not _place([_chimney(i, Vector2i(key[1], key[2]), top)]).is_empty():
				taken.append(Vector2i(key[1], key[2]))
				break
	return taken


## How many dormers, as (x, z, side), stand right before or behind a point of the roof.
static func _in_line(spot: Vector2i, dormers: Array) -> int:
	return dormers.filter(func(d: Vector3i) -> bool: return absi(spot.x - d.x if ALONG[d.z].x != 0 else spot.y - d.y) < 2).size()


func _chimneys(points: Array, peaks: Array, top: int, crest: Array[Vector2i], dormers: Array[Vector3i]) -> Array[Vector2i]:
	var place := int(_say("place"))
	var peak: int = _level[peaks[0]]
	var taken: Array[Vector2i] = []
	var stacks: Variant = _say("stacks")
	if stacks is not String and int(stacks) == 0:
		return taken
	# Best on a ridge, then not in line with a dormer, then far from the crest; else as few steps below the ridge as may be.
	var within: Array[Vector2i] = []
	var merit := {}
	var fit := stacks is String
	for spot: Vector2i in points:
		# One that comes by itself stands nowhere but on a ridge.
		if fit and _off_the_ridge(spot) != 0:
			continue
		if (_level[spot] >= 1 and ROUND.all(func(step: Vector2i) -> bool: return _half.has(spot + step))
				and crest.all(func(q: Vector2i) -> bool: return _apart(spot, q) > 1)):
			within.append(spot)
			var near := crest.filter(func(q: Vector2i) -> bool: return _apart(spot, q) < 3)
			merit[spot] = Vector3i(_off_the_ridge(spot), 2 * _in_line(spot, dormers) + near.size(), peak - _level[spot])
	# Two stand towards the ends of a ridge.
	var low: Vector2i = peaks[0]
	var high: Vector2i = peaks[0]
	for spot: Vector2i in peaks:
		low = Vector2i(mini(low.x, spot.x), mini(low.y, spot.y))
		high = Vector2i(maxi(high.x, spot.x), maxi(high.y, spot.y))
	var ends := _ranked(within, merit, func(p: Vector2i) -> int: return absi(2 * p.x - low.x - high.x) + absi(2 * p.y - low.y - high.y))
	if fit:
		taken = _pair(within, merit, low, high, top)
	for i in 0 if not taken.is_empty() else 1 if fit else int(stacks):
		var spots := ends
		if not fit and int(stacks) == 2:
			if not taken.is_empty():
				spots = ends.filter(func(p: Vector2i) -> bool: return _apart(p, taken[0]) >= 2)
				spots = _ranked(spots, merit, func(p: Vector2i) -> int: return _apart(p, taken[0]))
		elif not ends.is_empty():
			var best := within.filter(func(p: Vector2i) -> bool: return merit[p] == merit[ends[0]])
			if fit and _say("crest") != null:
				var roomy := best.filter(func(p: Vector2i) -> bool: return peaks.any(func(q: Vector2i) -> bool: return _apart(p, q) > 1))
				best = best if roomy.is_empty() else roomy
			var first := pick(place, 5, best.size())
			spots = best.slice(first) + best.slice(0, first) + ends.filter(func(p: Vector2i) -> bool: return p not in best)
		for spot: Vector2i in spots:
			if not _place([_chimney(i, spot, top)]).is_empty():
				taken.append(spot)
				break
	return taken


## The chimneys of a roof over two hearths, thick and high over the kitchen, thin over a room, each near the
## middle of its share of the ridge. The shape that the look names is one of them, whichever it is nearer to.
## Nothing where the ridge is too short for both.
func _pair(within: Array[Vector2i], merit: Dictionary, low: Vector2i, high: Vector2i, top: int) -> Array[Vector2i]:
	var named: String = _say("stack")
	var broad := func(stack: String) -> int: return _size("stack_%s" % stack)[1].x
	var thick := named if 2 * broad.call(named) > broad.call("wide") + broad.call("square") else "wide"
	var thin := named if thick == "wide" and named != "wide" else "square"
	var clear := within.filter(func(p: Vector2i) -> bool: return merit[p].y == 0)
	var keys: Array[Array] = []
	for p: Vector2i in clear:
		for q: Vector2i in clear:
			if _apart(p, q) >= int(_rules.apart):
				var off := (p * 4 - low * 3 - high).abs() + (q * 4 - low - high * 3).abs()
				keys.append([merit[p].z + merit[q].z, off.x + off.y, p.x, p.y, q.x, q.y])
	keys.sort_custom(_less)
	for key in keys:
		var spots: Array[Vector2i] = [Vector2i(key[2], key[3]), Vector2i(key[4], key[5])]
		if not _place([_chimney(0, spots[0], top, thick, int(_rules.kitchen)) + _chimney(1, spots[1], top, thin)]).is_empty():
			return spots
	return []


## The parts of a chimney from inside the roof up; `kind` where the look does not say it of this very one.
func _chimney(i: int, spot: Vector2i, top: int, kind := "", more := 0) -> Array:
	var own := -1
	var entries: Array = _look.get("own", [])
	for n in entries.size():
		if own < 0 and entries[n].has("chimney") and int(entries[n].chimney) == i:
			own = n
	var look := _look if kind == "" else _look.merged({"stack": kind}, true)
	var stack := "stack_%s" % choice(_catalog, look, "stack", 0, own)
	var parts: Array = []
	var y := _base + _heights[maxi(_level[spot] - 1, 0)]
	while y < top + 12 + more:
		parts.append([stack, Vector3i(HALF * spot.x, y, HALF * spot.y), 0, _k, "top", own])
		y += 8
	parts.append(["%s_%s" % [stack, choice(_catalog, _look, "stack_top", 0, own)], Vector3i(HALF * spot.x, y, HALF * spot.y), 0, _k, "top", own])
	return parts


static func _apart(p: Vector2i, q: Vector2i) -> int:
	return maxi(absi(p.x - q.x), absi(p.y - q.y))


## Points of the roof by merit, then the furthest first.
static func _ranked(spots: Array, merit: Dictionary, far: Callable) -> Array:
	var keys: Array[Array] = []
	for spot: Vector2i in spots:
		keys.append([merit[spot].x, merit[spot].y, merit[spot].z, -far.call(spot), spot.x, spot.y])
	keys.sort_custom(_less)
	return keys.map(func(key: Array) -> Vector2i: return Vector2i(key[4], key[5]))


## 0 on a ridge, 1 on a slope, 2 on the line where two slopes meet.
func _off_the_ridge(spot: Vector2i) -> int:
	var slope := false
	for along: Vector2i in [Vector2i(1, 0), Vector2i(0, 1)]:
		var before: int = _level.get(spot - along, 0) - _level[spot]
		var after: int = _level.get(spot + along, 0) - _level[spot]
		if before < 0 and after < 0:
			return 0
		slope = slope or (before == 0 and after == 0)
	return 1 if slope else 2


func _rim() -> Dictionary:
	var bared := {}
	var cover: String = _say("cover")
	var gable: String = _say("gable")
	var barge: Variant = _say("barge")
	var under: Variant = _say("eaves")
	var apex: Variant = _say("apex")
	var attic: Variant = _say("attic")
	var lit: bool = _say("dormer_every") == "one"
	var sides := {}
	for tile: Vector2i in _sorted(_half):
		for side in 4:
			if not _inside.has(tile + SIDES[side]):
				var middle := tile * 2 + Vector2i.ONE + SIDES[side]
				sides[Vector3i(tile.x, tile.y, side)] = Vector2i(_level[(middle - ALONG[side]) / 2], _level[(middle + ALONG[side]) / 2])
	for edge: Vector3i in sides:
		var tile := Vector2i(edge.x, edge.y)
		var side := edge.z
		var out := SIDES[side]
		var along := ALONG[side]
		var left: int = sides[edge].x
		var right: int = sides[edge].y
		var middle := tile * HALF + Vector2i(8, 8) + out * 8
		var low := mini(left, right)
		var eave := left == 0 and right == 0
		var first := (tile.x if along.x != 0 else tile.y) % 2 == (0 if along.x + along.y > 0 else 1)
		for band in low:
			_put("gable_%s_%s_%d" % [gable, "b" if first else "a", _rise(band)], middle.x, _base + _heights[band], middle.y, side, "gable")
		if left != right:
			_put("gable_%s_%s_%d" % [gable, "up" if left < right else "down", _rise(low)], middle.x, _base + _heights[low], middle.y, side, "gable")
		if _built_on(tile + out):
			bared[tile] = true
			continue
		for i: int in [-1, 1]:
			var across := tile + along * i + out
			var other := Vector3i(across.x, across.y, posmod(side - i, 4))
			if sides.has(other):
				var theirs: bool = sides[other] == Vector2i.ZERO
				if eave and theirs:
					if i < 0:
						_put(cover + "_eave_in", middle.x - 8 * along.x, _base, middle.y - 8 * along.y, side, "roof")
						if under != null:
							_put("eaves_%s_in" % under, middle.x - 8 * along.x, _base, middle.y - 8 * along.y, side, "edge")
					continue
				if (eave and not theirs) or (eave == theirs and side > other.z):
					bared[tile] = true
					continue
			var at := middle + along * 4 * i
			if eave:
				_put(cover + "_eave", at.x, _base, at.y, side, "roof")
				if under != null:
					_put("eaves_%s" % under, at.x, _base, at.y, side, "edge")
				continue
			var part := "flat"
			if left != right:
				part = "%s_%s_%d" % ["up" if left < right else "down", "near" if (i < 0) == (left < right) else "far", _rise(low)]
			_put("%s_verge_%s" % [cover, part], at.x, _base + _heights[low], at.y, side, "roof")
			if barge != null:
				_put("barge_%s_%s" % [barge, part], at.x, _base + _heights[low], at.y, side, "edge")
		var beyond := Vector3i(tile.x + along.x, tile.y + along.y, side)
		if left < right and sides.has(beyond) and sides[beyond].y < sides[beyond].x and not _built_on(tile + along + out):
			var at := middle + along * 8
			if apex != null:
				var on := at if barge != null else at - out
				_gables.append([["apex_%s" % apex, Vector3i(on.x, _base + _heights[right], on.y), side, _k, "edge", -1], 0])
			if attic != null and _heights[right] >= int(_rules.attic_from) and not lit:
				_gables.append([["attic_%s" % attic, Vector3i(at.x, _base, at.y), side, _k, "attic", -1], 0])
		# By itself the opening is halfway between the wall and the roof, also below the hip of a half-hipped gable.
		if lit and attic != null and left < right and _heights[right] >= int(_rules.attic_from):
			var n := 1
			while sides.get(edge + Vector3i(along.x, along.y, 0) * n) == Vector2i(right, right):
				n += 1
			var end: Vector2i = sides.get(edge + Vector3i(along.x, along.y, 0) * n, Vector2i(-1, 0))
			if end.x == right and end.y < right and not range(n + 1).any(func(i: int) -> bool: return _built_on(tile + along * i + out)):
				# Goods are lifted over the door that they leave by; elsewhere the gable has a vent.
				var name := "attic_%s" % ("vent" if _goods() and not _with_door.has(Vector3i(tile.x / 2, tile.y / 2, side)) else attic)
				var size := _size(name)
				# What of it is beyond the level part of the edge.
				var past := maxi(0, size[1].x - 8 * (n - 1))
				var spare := maxi(0, _heights[right] - ceili(past * _rise(right - 1) / float(HALF)) - size[1].y)
				var at := middle + along * 8 * n
				_gables.append([[name, Vector3i(at.x, _base + spare / 2, at.y), side, _k, "attic", -1], spare - spare / 2])
		var after := Vector3i(tile.x, tile.y, (side + 1) % 4)
		var diagonal := tile + along + out
		if sides.has(after) and not _inside.has(diagonal) and not _built_on(diagonal) and not _built_on(tile + along):
			var on: bool = sides[after] == Vector2i.ZERO
			var name := "_out_%s_%s" % ["eave" if eave else "verge", "eave" if on else "verge"]
			_put(cover + name, middle.x + 8 * along.x, _base + _heights[right], middle.y + 8 * along.y, side, "roof")
			if under != null and (eave or on):
				var hung := "out" if eave and on else "right" if eave else "left"
				_put("eaves_%s_%s" % [under, hung], middle.x + 8 * along.x, _base + _heights[right], middle.y + 8 * along.y, side, "edge")
	return bared


func _built_on(tile: Vector2i) -> bool:
	return _beside.has(Vector2i(floori(tile.x / 2.0), floori(tile.y / 2.0)))
