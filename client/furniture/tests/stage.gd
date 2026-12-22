extends RefCounted
## Where everything of a picture stands: the boxes of its ground, walls and windows, and each piece's
## origin and quarter turns. The pictures draw this and nothing else, and furniture_test.gd compares it
## with what tools/art/furniture/scenes.py makes of the same plans, where the tests see that each thing
## stands on, hangs from or is fixed to something.
##
## A plan of `pieces` ([id, x, z, quarter turns]) has:
##   floor, size, corner   the material and the cells of the floor: [wide, deep] from cell `corner` ([0, 0]).
##            Walls stand behind it and at its left.
##   tops     [id, table, [x, z] of the table's cell, x, z on its surface from its middle].
##   people   [x, y, z, heading in degrees]; `lying` are on their backs, soles at [x, y, z].
##   windows  [x, z, quarter turns] of the wall piece that frames one.
##   upper    cells [x0, z0, x1, z1] of a second storey, but for the opening of the flight in `pieces`,
##            whose rails come with it; `above` are the pieces on it.
##   covered  the storey above has a floor of the same material over every cell. Its lamps hang from it.
##            A picture that looks in from above leaves this floor out.
##   colours, centre, from, tread   the choice for each slot, the view, the tread a figure is held on.

const Furniture := preload("res://furniture/furniture.gd")
## A wall is drawn this thick, and stands on the ground beside the floor.
const WALL := 0.1875
const GROUND := 0.25
const REACH := 12.0


static func _row(kind: String, low: Vector3, high: Vector3) -> Array:
	return [kind, low, high]


## {boxes: [[kind, low, high]], pieces: [[id, origin, turns, part]]} of a room or a stair.
static func of(plan: Dictionary) -> Dictionary:
	var measures: Dictionary = Furniture.catalog().storey
	var height: float = measures.height
	var under: float = measures.floor_thickness
	var corner: Array = plan.get("corner", [0, 0])
	var low := Vector2(corner[0], corner[1])
	var high := low + Vector2(plan.size[0], plan.size[1]) - Vector2.ONE
	var deck: String = "upper_floor_" + str(plan.floor)
	var pieces := []
	for x in range(int(low.x), int(high.x) + 1):
		for z in range(int(low.y), int(high.y) + 1):
			pieces.append([deck, Vector3(x, 0, z), 0, "floor"])
	var boxes := [_row("ground", Vector3(-REACH, -under - GROUND, -REACH), Vector3(high.x + REACH, -under, high.y + REACH))]
	var tall: float = height if plan.has("upper") else measures.clear
	boxes.append(_row("back", Vector3(low.x - 0.5 - WALL, -under, low.y - 0.5 - WALL), Vector3(high.x + 0.5, tall, low.y - 0.5)))
	boxes.append(_row("left", Vector3(low.x - 0.5 - WALL, -under, low.y - 0.5), Vector3(low.x - 0.5, tall, high.y + 0.5)))
	for window: Array in plan.get("windows", []):
		boxes.append_array(_window(Vector3(window[0], 0, window[1]), window[2]))
	var opening := []
	for entry: Array in plan.pieces:
		pieces.append([entry[0], _rest(entry[0], Vector3(entry[1], 0, entry[2]), entry[3]), int(entry[3]), "piece"])
		var storey: Variant = Furniture.row(entry[0]).storey
		if storey != null and storey.part == "flight":
			for cell: Array in storey.opening:
				opening.append(Vector2(entry[1] + cell[0], entry[2] + cell[1]))
			for rail: Dictionary in storey.rails:
				pieces.append([rail.id, Vector3(entry[1] + rail.cell[0], height, entry[2] + rail.cell[1]), int(rail.turns), "piece"])
	for area: Array in plan.get("upper", []):
		for x in range(int(area[0]), int(area[2]) + 1):
			for z in range(int(area[1]), int(area[3]) + 1):
				if Vector2(x, z) not in opening:
					pieces.append([deck, Vector3(x, height, z), 0, "upper"])
	for entry: Array in plan.get("above", []):
		pieces.append([entry[0], _rest(entry[0], Vector3(entry[1], height, entry[2]), entry[3]), int(entry[3]), "piece"])
	for entry: Array in plan.tops:
		for i in plan.pieces.size():
			var table: Array = plan.pieces[i]
			if table[0] == entry[1] and table[1] == entry[2][0] and table[2] == entry[2][1]:
				var at := _rest(table[0], Vector3(table[1], 0, table[2]), table[3])
				var top: Dictionary = Furniture.row(table[0]).tops[0]
				pieces.append([entry[0], at + _turned(Vector3(entry[3], top.height, entry[4]), table[3]), int(table[3]), "piece"])
	return {"boxes": boxes, "pieces": pieces}


## One piece by itself on open ground, with what it needs: a wall, a ceiling, a pit.
static func alone(id: String) -> Dictionary:
	var row := Furniture.row(id)
	var low: Array = row.box.min
	var high: Array = row.box.max
	var measures: Dictionary = Furniture.catalog().storey
	var far := Vector3(REACH, 0, REACH)
	var boxes := []
	if row.opening:
		var bottom := float(low[1])
		boxes = [
			_row("ground", Vector3(-REACH, -GROUND, -REACH), Vector3(-0.5, 0, REACH)),
			_row("ground", Vector3(0.5, -GROUND, -REACH), far),
			_row("ground", Vector3(-0.5, -GROUND, -REACH), Vector3(0.5, 0, -0.5)),
			_row("ground", Vector3(-0.5, -GROUND, 0.5), Vector3(0.5, 0, REACH)),
			_row("ground", Vector3(-0.5, bottom - GROUND, -0.5), Vector3(0.5, bottom, 0.5)),
		]
	else:
		boxes = [_row("ground", Vector3(-REACH, -GROUND, -REACH), far)]
	var at := _rest(id, Vector3.ZERO, 0)
	var pieces := []
	match row.mount:
		"wall":
			boxes.append(_row("back", Vector3(minf(-0.5, low[0]), 0, -0.5 - WALL), Vector3(maxf(0.5, high[0]), maxf(measures.clear, high[1]), -0.5)))
		"ceiling":
			pieces.append(["upper_floor_wood", Vector3(0, measures.height, 0), 0, "over"])
		"edge", "slab":
			# Lifted by as much of it as hangs below the floor it belongs to.
			at.y = -float(low[1])
	pieces.append([id, at, 0, "piece"])
	return {"boxes": boxes, "pieces": pieces}


## The floor over a room whose plan is `covered`.
static func over(plan: Dictionary) -> Array:
	var pieces := []
	if plan.get("covered", false):
		for x in int(plan.size[0]):
			for z in int(plan.size[1]):
				pieces.append(["upper_floor_" + str(plan.floor), Vector3(x, Furniture.catalog().storey.height, z), 0, "over"])
	return pieces


## A quarter turn takes [x, z] to [z, -x].
static func _turned(at: Vector3, quarters: int) -> Vector3:
	for i in quarters:
		at = Vector3(at.z, at.y, -at.x)
	return at


## The origin of a piece at a cell: wall pieces stand against the far side of their cell, ceiling
## pieces hang from the floor above.
static func _rest(id: String, cell: Vector3, quarters: int) -> Vector3:
	match Furniture.row(id).mount:
		"wall":
			return cell + _turned(Vector3(0, 0, -0.5), quarters)
		"ceiling":
			return cell + Vector3(0, Furniture.catalog().storey.clear, 0)
	return cell


## The window v2's houses show, on the wall behind a cell: 20 cells wide, 16 to 36 high, two panes.
static func _window(cell: Vector3, quarters: int) -> Array:
	var boxes := []
	for part: Array in [["frame", [-10, 16, -16, 10, 36, -15.75]], ["pane", [-8, 19, -16, -1, 33, -15.5]], ["pane", [1, 19, -16, 8, 33, -15.5]]]:
		var a := cell + _turned(Vector3(part[1][0], part[1][1], part[1][2]) / 32.0, quarters)
		var b := cell + _turned(Vector3(part[1][3], part[1][4], part[1][5]) / 32.0, quarters)
		boxes.append(_row(part[0], a.min(b), a.max(b)))
	return boxes


## The stage in words, all lengths in 1/128 m, as scenes.py writes it.
static func words(stage: Dictionary) -> String:
	var lines := PackedStringArray()
	for box: Array in stage.boxes:
		lines.append("%s %s %s" % [box[0], _units(box[1]), _units(box[2])])
	for piece: Array in stage.pieces:
		lines.append("%s %s %d %s" % [piece[0], _units(piece[1]), piece[2], piece[3]])
	return "\n".join(lines)


static func _units(at: Vector3) -> String:
	var held := at * 128.0
	# What lies between two steps is written so that it equals nothing.
	return "%d,%d,%d" % [roundi(held.x), roundi(held.y), roundi(held.z)] if held.is_equal_approx(held.round()) else str(held)
