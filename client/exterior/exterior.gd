extends RefCounted
## The outsides of buildings, read from the files tools/art/exterior writes: names, colours and
## numbers in res://exterior/catalog.json, the parts in one geometry file a set. The contract is that
## package's docstring. A building is what goccha.map writes: {"storeys": [{"rows": [...]}], "look": {...}}.
##
## Nothing here runs until someone asks for a building. Do not preload the list or the parts from a
## script the game loads at start.

const Plan := preload("res://exterior/exterior_plan.gd")
const Outside := preload("res://exterior/exterior_outside.gd")
const FOLDER := "res://exterior/"
## Rectangles of different sizes meet along their edges, where the ground can show through as single
## dark pixels. Each one is drawn this much wider, in voxels, and as much again as its face stands out:
## with less, the edges of every box would come apart.
const LAP := 0.02
## Where two colours overlap by that, the darker one is this much further out at most, so that their
## border is a line. Less than the step between two layers.
const DARKER := 0.06
## Edge overlap [m] for joined outsides, where every voxel face is drawn once on its own plane:
## closes T-junction cracks (a twentieth of a pixel at the closest, as furniture.gd does) without
## double-drawing seams when the building turns see-through.
const JOINED_LAP := 0.0002
const TOPS := ["gable", "attic", "roof", "edge", "top"]
const MATTE_ROUGHNESS := 0.95

static var _catalog := {}
static var _where := {}
static var _parts := {}
static var _keys := {}
static var _matte: StandardMaterial3D
static var _glowing := {}
static var _shades := {}
## Part and turns -> its rectangles turned, 7 integers each.
static var _turned := {}


static func catalog() -> Dictionary:
	if _catalog.is_empty():
		_catalog = _read("catalog.json")
		for name: String in _catalog.sets:
			for part: String in _catalog.sets[name].parts:
				_where[part] = name
	return _catalog


## Everything read so far; for the check that the game starts without it.
static func loaded() -> int:
	return _catalog.size() + _parts.size()


## The look of a use whose owner chose nothing. Empty, with an error, for a use the list does not have.
## It belongs to the caller: nothing in it is shared with the list or with another look.
static func look(use: String, seed: int) -> Dictionary:
	var trades: Dictionary = catalog().trades
	if not trades.has(use):
		push_error("there is no use %s" % use)
		return {}
	var found := {}
	for field: String in _catalog.look:
		found[field] = _catalog.look[field].default
	var groups: Array = trades[use].groups
	for i in groups.size():
		found.merge(groups[i][Plan.pick(seed, i, groups[i].size())], true)
	return found.duplicate(true)


## Why a building cannot be drawn, in words for a log; empty when it can. The same words as plan.py's.
static func refusals(building: Dictionary) -> PackedStringArray:
	var wrong := PackedStringArray()
	var rules: Dictionary = catalog().rules
	var largest := int(rules.largest)
	if not building.get("storeys") is Array:
		return ["storeys is not a list"]
	var storeys: Array = building.storeys
	if storeys.is_empty() or storeys.size() > int(rules.highest):
		return ["%d storeys; a building has 1 to %d" % [storeys.size(), rules.highest]]
	for k in storeys.size():
		var lines: Variant = storeys[k].get("rows") if storeys[k] is Dictionary else null
		if not lines is Array or not lines.all(func(row: Variant) -> bool: return row is String):
			return ["storey %d has no rows" % k]
	for storey: Dictionary in storeys:
		for row: String in storey.rows:
			if row.lstrip("#wd._") != "":
				return ["a row holds a mark other than # w d . _"]
	var below := {}
	for k in storeys.size():
		var cells := Plan.cells_of(storeys[k].rows)
		var order := cells.keys()
		order.sort()
		if cells.is_empty():
			wrong.append("storey %d has no cell" % k)
		elif order.any(func(cell: Vector2i) -> bool: return maxi(cell.x, cell.y) >= largest):
			wrong.append("storey %d is longer than %d cells" % [k, largest])
		var past := order.filter(func(cell: Vector2i) -> bool: return k > 0 and not below.has(cell))
		if not past.is_empty():
			wrong.append("storey %d reaches past the storey below at %s" % [k, past[0]])
		below = cells
	var beside: Variant = building.get("beside", [])
	if not beside is Array or not beside.all(func(cell: Variant) -> bool: return not _place(cell, -largest, 2 * largest).is_empty()):
		wrong.append("beside is not a list of cells")
	var fires: Variant = building.get("fires", [])
	if not fires is Array or not fires.all(func(cell: Variant) -> bool: return not _place(cell, 0, largest - 1).is_empty()):
		wrong.append("fires is not a list of cells")
	var chosen: Variant = building.get("look", {})
	if not chosen is Dictionary:
		wrong.append("look is not a set of choices")
		return wrong
	for field: String in chosen:
		if field == "own":
			continue
		var about: Dictionary = _catalog.look.get(field, {})
		if about.is_empty():
			wrong.append("look.%s is not a field" % field)
		elif about.storeys and (not chosen[field] is Array or chosen[field].is_empty()):
			wrong.append("look.%s is not a list" % field)
		else:
			for value: Variant in chosen[field] if about.storeys else [chosen[field]]:
				var said := _unknown(value, about)
				if said != "":
					wrong.append("look.%s: %s" % [field, said])
	if not chosen.get("own", []) is Array:
		wrong.append("look.own is not a list")
		return wrong
	var places := []
	var entries: Array = chosen.get("own", [])
	for i in entries.size():
		var place := _own_place(entries[i])
		if place.is_empty():
			wrong.append("look.own %d names no place" % i)
			places.append(null)
			continue
		if place in places:
			wrong.append("look.own %d names the place of %d again" % [i, places.find(place)])
		places.append(place)
		var chimney: bool = entries[i].has("chimney")
		for field: String in entries[i]:
			if field in (["chimney"] if chimney else ["storey", "at", "side"]):
				continue
			var about: Dictionary = _catalog.look.get(field, {})
			var said := _unknown(entries[i][field], about) if not about.is_empty() else ""
			if about.get("own") not in (["chimney"] if chimney else ["window", "door"]):
				wrong.append("look.own %d: %s is not a choice for this place" % [i, field])
			elif said != "":
				wrong.append("look.own %d.%s: %s" % [i, field, said])
	return wrong


## What is wrong with a value for a field, or nothing.
static func _unknown(value: Variant, about: Dictionary) -> String:
	if value == null:
		return "" if about.optional else "this cannot be left out"
	var choices: Variant = about.choices
	if choices is String:
		choices = _catalog.colours if choices == "colours" else _catalog.choices[choices]
	if value is String:
		return "" if choices.has(value) else "there is no %s" % value
	return "" if choices is Array and _whole(value, 0, 99) and choices.has(float(value)) else "this is no choice"


## Whether this is a whole number of the range. JSON gives 3 as 3.0; true is no number.
static func _whole(value: Variant, low: int, high: int) -> bool:
	return (value is int or value is float) and value >= low and value <= high and int(value) == value


## Two whole numbers, x and z; empty for anything else.
static func _place(at: Variant, low: int, high: int) -> Array:
	if not at is Array or at.size() != 2 or not at.all(func(n: Variant) -> bool: return _whole(n, low, high)):
		return []
	return [int(at[0]), int(at[1])]


## The chimney or the opening an entry of `own` is for; empty where it names neither.
static func _own_place(entry: Variant) -> Array:
	if not entry is Dictionary:
		return []
	if entry.has("chimney"):
		return [int(entry.chimney)] if _whole(entry.chimney, 0, 1) else []
	var at := _place(entry.get("at"), 0, int(_catalog.rules.largest) - 1)
	if at.is_empty() or not _whole(entry.get("storey"), 0, int(_catalog.rules.highest) - 1) or entry.get("side", "south") not in Plan.SIDE_NAMES:
		return []
	return [int(entry.storey), at[0], at[1], entry.get("side", "any")]


## The building's meshes by [storey, layer, side], so that what hides the inside can be left out:
## the layers gable, attic, roof, edge and top, the storeys above, and what is on the sides that face
## the camera. Those five layers have side -1.
## Origin at the building's north-west corner on the ground. Empty, with an error, if it is refused.
static func meshes(building: Dictionary) -> Dictionary:
	var wrong := refusals(building)
	if not wrong.is_empty():
		push_error("; ".join(wrong))
		return {}
	var groups := {}
	for placement in Plan.assemble(building, catalog()):
		var layer: String = placement[4]
		# A corner stands between two sides and goes with the first, which its turns name.
		var group := [placement[3], layer, -1 if layer in TOPS else placement[2]]
		if not groups.has(group):
			groups[group] = []
		groups[group].append(placement)
	var tint := {}
	var built := {}
	for group: Array in groups:
		var sheet := Sheet.new()
		_draw(sheet, groups[group], building.get("look", {}), tint)
		built[group] = sheet.built(paint_of)
	return built


## A building seen from outside, its origin at the north-west corner on the ground. Null, with an
## error, if it is refused. For looking inside, show what `meshes` gives instead.
static func outside(building: Dictionary) -> Outside:
	var drawn := draw(building)
	return stand(drawn) if drawn != null else null


## The work of `outside` without anything of the engine's that is drawn, so that a thread may do it.
## One building at a time, and nothing else may be asked of this file meanwhile: they share what is
## read and turned.
static func draw(building: Dictionary) -> Drawn:
	var wrong := refusals(building)
	if not wrong.is_empty():
		push_error("; ".join(wrong))
		return null
	var placements := Plan.assemble(building, catalog())
	var drawn := Drawn.new()
	for face in 6:
		drawn.sheets.append(Sheet.new())
	_draw_joined(drawn.sheets, placements, building.get("look", {}), _covered(placements))
	drawn.shade = _shade(placements, building.get("look", {}))
	return drawn


## Stands what `draw` made. For the thread that draws the screen.
static func stand(drawn: Drawn) -> Outside:
	var bodies: Array[ArrayMesh] = []
	for sheet in drawn.sheets:
		bodies.append(sheet.built(paint_of))
	var shape := ArrayMesh.new()
	shape.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, drawn.shade)
	return Outside.new(bodies, shape)


## The outside of a building, ready to stand.
class Drawn:
	## By the way their faces look, as Outside has them.
	var sheets: Array[Sheet] = []
	## The arrays of what casts the shadow.
	var shade: Array

	## [arrays, [Color, glow]] of all the faces of one paint, whichever way they look; what does not
	## glow first, with an empty paint.
	func surfaces() -> Array[Array]:
		var points := PackedVector3Array()
		var normals := PackedVector3Array()
		var colours := PackedColorArray()
		var by_paint := {[]: PackedInt32Array()}
		for sheet in sheets:
			var from := points.size()
			points.append_array(sheet.points)
			normals.append_array(sheet.normals)
			colours.append_array(sheet.colours)
			for paint: Array in [[]] + sheet.glowing.keys():
				if not by_paint.has(paint):
					by_paint[paint] = PackedInt32Array()
				for corner: int in sheet.corners if paint.is_empty() else sheet.glowing[paint]:
					by_paint[paint].push_back(from + corner)
		var found: Array[Array] = []
		for paint: Array in by_paint:
			var arrays := []
			arrays.resize(Mesh.ARRAY_MAX)
			arrays[Mesh.ARRAY_VERTEX] = points
			arrays[Mesh.ARRAY_NORMAL] = normals
			arrays[Mesh.ARRAY_COLOR] = colours
			arrays[Mesh.ARRAY_INDEX] = by_paint[paint]
			found.append([arrays, paint])
		return found


## [Color, glow] of a key at a storey and an opening, kept in `tint` for the building at hand.
static func _colour(look_: Dictionary, tint: Dictionary, key: String, storey: int, own: int) -> Array:
	var place := [key, storey, own]
	if not tint.has(place):
		if _catalog.fixed.has(key):
			tint[place] = [Color(str(_catalog.fixed[key][0])), float(_catalog.fixed[key][1])]
		else:
			var name: String = Plan.choice(_catalog, look_, _catalog.slots[key.get_slice("_", 0)], storey, own)
			var colour: Dictionary = _catalog.colours[name]
			var shade := key.get_slice("_", 1) if "_" in key else ""
			tint[place] = [Color(str(colour.shades[shade])), float(colour.glow)]
	return tint[place]


static func _part(name: String) -> PackedInt32Array:
	if not _parts.has(name):
		var from: String = _where[name]
		var data := _read(_catalog.sets[from].file)
		_keys[from] = data["keys"]
		for part: String in data.parts:
			_parts[part] = PackedInt32Array(data.parts[part])
	return _parts[name]


static func _rectangles(part: String, turns: int) -> PackedInt32Array:
	var name := [part, turns]
	if not _turned.has(name):
		_turned[name] = _turn(_part(part), 7, turns)
	return _turned[name]


## Rectangles of `size` integers after quarter turns: +x goes to -z, and +z to +x.
static func _turn(numbers: PackedInt32Array, size: int, turns: int) -> PackedInt32Array:
	var found := numbers.duplicate()
	for quarter in turns:
		for at in range(0, found.size(), size):
			var face := found[at]
			var plane := found[at + 1]
			var u := found[at + 2]
			var v := found[at + 3]
			var wide := found[at + 4]
			var high := found[at + 5]
			match face / 2:
				0:  # u is y and v is z; then u is x and v is y.
					found[at] = 5 - face
					found[at + 1] = -plane
					found[at + 2] = v
					found[at + 3] = u
					found[at + 4] = high
					found[at + 5] = wide
				1:  # u is z and v is x.
					found[at + 2] = -v - high
					found[at + 3] = u
					found[at + 4] = high
					found[at + 5] = wide
				2:  # u is x and v is y; then u is y and v is z.
					found[at] = face - 4
					found[at + 2] = v
					found[at + 3] = -u - wide
					found[at + 4] = high
					found[at + 5] = wide
	return found


## Which rectangles nobody can see, since other parts lie against all of them: indexes by placement.
## What a drawn face looks away from is solid, so where two look at each other both are buried.
static func _covered(placements: Array) -> Array[Dictionary]:
	const WORD := 48
	const FAR := 4096
	var filled := {}
	for placement: Array in placements:
		var numbers := _rectangles(placement[0], placement[2])
		for at in range(0, numbers.size(), 7):
			var off := Loose.at_(numbers[at], placement[1])
			var plane := (((numbers[at + 1] + off.x + FAR) * 8 + numbers[at]) * FAR * 2)
			var low := numbers[at + 2] + off.y + FAR
			var end := low + numbers[at + 4]
			var first := numbers[at + 3] + off.z + FAR / 2
			var w0 := low / WORD
			var w1 := (end - 1) / WORD
			if w0 == w1:
				var bits := (1 << (end - w0 * WORD)) - (1 << (low - w0 * WORD))
				for v in range(first, first + numbers[at + 5]):
					var key := (plane + v) * 256 + w0
					filled[key] = filled.get(key, 0) | bits
			else:
				for word in range(w0, w1 + 1):
					var from := maxi(low - word * WORD, 0)
					var bits := (1 << mini(end - word * WORD, WORD)) - (1 << from)
					for v in range(first, first + numbers[at + 5]):
						var key := (plane + v) * 256 + word
						filled[key] = filled.get(key, 0) | bits
	var found: Array[Dictionary] = []
	for placement: Array in placements:
		var numbers := _rectangles(placement[0], placement[2])
		var gone := {}
		for at in range(0, numbers.size(), 7):
			var off := Loose.at_(numbers[at], placement[1])
			var plane := (((numbers[at + 1] + off.x + FAR) * 8 + (numbers[at] ^ 1)) * FAR * 2)
			var low := numbers[at + 2] + off.y + FAR
			var end := low + numbers[at + 4]
			var first := numbers[at + 3] + off.z + FAR / 2
			var w0 := low / WORD
			var w1 := (end - 1) / WORD
			var hidden := true
			if w0 == w1:
				var bits := (1 << (end - w0 * WORD)) - (1 << (low - w0 * WORD))
				for v in range(first, first + numbers[at + 5]):
					if filled.get((plane + v) * 256 + w0, 0) & bits != bits:
						hidden = false
						break
			else:
				for word in range(w0, w1 + 1):
					var from := maxi(low - word * WORD, 0)
					var bits := (1 << mini(end - word * WORD, WORD)) - (1 << from)
					for v in range(first, first + numbers[at + 5]):
						if filled.get((plane + v) * 256 + word, 0) & bits != bits:
							hidden = false
							break
					if not hidden:
						break
			if hidden:
				gone[at] = true
		found.append(gone)
	return found


static func _shade(placements: Array, look_: Dictionary) -> Array:
	if _shades.is_empty():
		var data: Dictionary = _read("shades.json").parts
		for name: String in data:
			_shades[name] = PackedInt32Array(data[name])
	var cover: String = Plan.choice(catalog(), look_, "cover")
	var unit: float = _catalog.unit
	var points := PackedVector3Array()
	var corners := PackedInt32Array()
	var loose := Loose.new()
	for placement: Array in placements:
		var name: String = placement[0].trim_prefix(cover) if placement[4] == "roof" else placement[0]
		if not _shades.has(name):
			continue
		var turned := [name, placement[2], "shade"]
		if not _turned.has(turned):
			_turned[turned] = _turn(_shades[name], 6, placement[2])
		var numbers: PackedInt32Array = _turned[turned]
		for at in range(0, numbers.size(), 6):
			loose.add(numbers, at, placement[1], 0)
	var joined := loose.joined()
	for at in range(0, joined.size(), 7):
		Sheet.put(joined, at, Vector3i.ZERO, 0.0, 0.0, unit, points, corners)
	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = points
	arrays[Mesh.ARRAY_INDEX] = corners
	return arrays


## Rectangles of a whole building, 7 integers each, to join where one goes on from another.
class Loose:
	const WIDE := 4096  ## More than any rectangle is long [voxels].
	const PLACES := 16384  ## Places run from -PLACES / 2.
	const HALF := PLACES / 2
	## Paint, face, plane, v and height in one integer -> start * WIDE + width of each.
	var _strips := {}

	## What a place adds to a rectangle's plane, u and v.
	static func at_(face: int, origin: Vector3i) -> Vector3i:
		var axis := face / 2
		return Vector3i(origin[axis], origin[(axis + 1) % 3], origin[(axis + 2) % 3])

	func add(numbers: PackedInt32Array, at: int, origin: Vector3i, paint: int) -> void:
		var off := at_(numbers[at], origin)
		add_raw(numbers[at], numbers[at + 1] + off.x, numbers[at + 2] + off.y, numbers[at + 3] + off.z,
				numbers[at + 4], numbers[at + 5], paint)

	func add_raw(face: int, pl: int, u: int, v: int, wide: int, high: int, paint: int) -> void:
		var plane := (paint * 8 + face) * PLACES + pl + HALF
		var strip := (plane * PLACES + v + HALF) * WIDE + high
		if not _strips.has(strip):
			_strips[strip] = PackedInt64Array()
		_strips[strip].push_back((u + HALF) * WIDE + wide)

	## Along u first, then along v.
	func joined() -> PackedInt32Array:
		var columns := {}
		for strip: int in _strips:
			var plane := strip / WIDE / PLACES
			var across := strip % (WIDE * PLACES)
			for run in _runs(_strips[strip]):
				var column := plane * WIDE * PLACES + run
				if not columns.has(column):
					columns[column] = PackedInt64Array()
				columns[column].push_back(across)
		var found := PackedInt32Array()
		for column: int in columns:
			var plane := column / WIDE / PLACES
			for run in _runs(columns[column]):
				found.append_array([plane / PLACES % 8, plane % PLACES - HALF, column / WIDE % PLACES - HALF, run / WIDE - HALF,
						column % WIDE, run % WIDE, plane / PLACES / 8])
		return found

	## Joins what meets, end to start.
	static func _runs(pieces: PackedInt64Array) -> PackedInt64Array:
		pieces.sort()
		var found := PackedInt64Array()
		var end := -1
		for piece in pieces:
			if piece / WIDE == end:
				found[-1] += piece % WIDE
			else:
				found.push_back(piece)
				end = piece / WIDE
			end += piece % WIDE
		return found


## Rectangles on their way into a mesh.
class Sheet:
	const NORMALS: Array[Vector3] = [Vector3.RIGHT, Vector3.LEFT, Vector3.UP, Vector3.DOWN, Vector3.BACK, Vector3.FORWARD]
	var points := PackedVector3Array()
	var normals := PackedVector3Array()
	var colours := PackedColorArray()
	var corners := PackedInt32Array()
	## [Color, glow] -> corners.
	var glowing := {}

	## `paint` is [Color, glow, how far out, lap].
	func add(numbers: PackedInt32Array, at: int, origin: Vector3i, paint: Array, unit: float) -> void:
		var colour: Color = paint[0]
		var into := corners
		if paint[1] > 0.0:
			var lit := [colour, paint[1]]
			if not glowing.has(lit):
				glowing[lit] = PackedInt32Array()
			into = glowing[lit]
		put(numbers, at, origin, paint[2], paint[3], unit, points, into)
		var normal := NORMALS[numbers[at]]
		for corner in 4:
			normals.push_back(normal)
			colours.push_back(colour)

	## One rectangle, wider all round by `lap` and out of its plane by `proud`.
	static func put(numbers: PackedInt32Array, at: int, origin: Vector3i, proud: float, lap: float, unit: float,
			points: PackedVector3Array, corners: PackedInt32Array) -> void:
		var face := numbers[at]
		var axis := face / 2
		var next := (axis + 1) % 3
		var last := (axis + 2) % 3
		var a := Vector3.ZERO
		a[axis] = (numbers[at + 1] + origin[axis] + (proud if face % 2 == 0 else -proud)) * unit
		var low := (numbers[at + 2] + origin[next] - lap) * unit
		var left := (numbers[at + 3] + origin[last] - lap) * unit
		var high := low + (numbers[at + 4] + 2.0 * lap) * unit
		var right := left + (numbers[at + 5] + 2.0 * lap) * unit
		var b := a
		var c := a
		var d := a
		a[next] = low
		a[last] = left
		b[next] = high
		b[last] = left
		c[next] = high
		c[last] = right
		d[next] = low
		d[last] = right
		var first := points.size()
		points.push_back(a)
		points.push_back(b)
		points.push_back(c)
		points.push_back(d)
		# Godot draws clockwise faces.
		var turn := 1 if face % 2 == 0 else 0
		corners.push_back(first)
		corners.push_back(first + 1 + turn)
		corners.push_back(first + 2 - turn)
		corners.push_back(first)
		corners.push_back(first + 2 + turn)
		corners.push_back(first + 3 - turn)

	## `paint` gives the material of a paint, as paint_of does.
	func built(paint: Callable) -> ArrayMesh:
		var mesh := ArrayMesh.new()
		var arrays := []
		arrays.resize(Mesh.ARRAY_MAX)
		arrays[Mesh.ARRAY_VERTEX] = points
		arrays[Mesh.ARRAY_NORMAL] = normals
		arrays[Mesh.ARRAY_COLOR] = colours
		if not corners.is_empty():
			arrays[Mesh.ARRAY_INDEX] = corners
			mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
			mesh.surface_set_material(0, paint.call([]))
		for lit: Array in glowing:
			arrays[Mesh.ARRAY_INDEX] = glowing[lit]
			mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
			mesh.surface_set_material(mesh.get_surface_count() - 1, paint.call(lit))
		return mesh


## Draws the placements into one sheet.
static func _draw(sheet: Sheet, placements: Array, look_: Dictionary, tint: Dictionary) -> void:
	var paints: Array[Array] = []
	var known := {}
	for placement: Array in placements:
		var numbers := _rectangles(placement[0], placement[2])
		var mixed := _mixed(placement, look_, tint, paints, known)
		for at in range(0, numbers.size(), 7):
			sheet.add(numbers, at, placement[1], paints[mixed[numbers[at + 6]]], _catalog.unit)


## Draws the placements into six sheets by the way the faces look. `covered` leaves rectangles out, by
## placement; the others are deduplicated on each `(face, plane)` from the highest layer down so no
## voxel face is drawn twice (which would jump and double-blend when see-through), then joined where
## they go on from one part to the next.
static func _draw_joined(sheets: Array[Sheet], placements: Array, look_: Dictionary, covered: Array[Dictionary]) -> void:
	const WORD := 48
	const FAR := 4096
	var paints: Array[Array] = []
	var known := {}
	var tint := {}
	var loose := Loose.new()
	var lap := JOINED_LAP / float(_catalog.unit)
	var by_layer: Array[Array] = []
	for i in placements.size():
		var layer := int(_catalog.layers[placements[i][4]])
		while by_layer.size() <= layer:
			by_layer.append([])
		by_layer[layer].append(i)
	var claimed := {}
	for layer in range(by_layer.size() - 1, -1, -1):
		for i: int in by_layer[layer]:
			var placement: Array = placements[i]
			var numbers := _rectangles(placement[0], placement[2])
			var gone := covered[i]
			var mixed := _mixed_joined(placement, look_, tint, paints, known, lap)
			for at in range(0, numbers.size(), 7):
				if gone.has(at):
					continue
				var face := numbers[at]
				var off := Loose.at_(face, placement[1])
				var pl := numbers[at + 1] + off.x
				var u0 := numbers[at + 2] + off.y
				var v0 := numbers[at + 3] + off.z
				var wide := numbers[at + 4]
				var high := numbers[at + 5]
				var paint_id := mixed[numbers[at + 6]]
				var plane_key := (((pl + FAR) * 8 + face) * FAR * 2)
				var low := u0 + FAR
				var end := low + wide
				var first := v0 + FAR / 2
				var w0 := low / WORD
				var w1 := (end - 1) / WORD
				if w0 == w1:
					var from := low - w0 * WORD
					var to := end - w0 * WORD
					var bits := (1 << to) - (1 << from)
					var run_v := -1
					for dv in high:
						var key := (plane_key + first + dv) * 256 + w0
						var prev: int = claimed.get(key, 0)
						var has := prev & bits
						if has == 0:
							claimed[key] = prev | bits
							if run_v < 0:
								run_v = dv
							continue
						if run_v >= 0:
							loose.add_raw(face, pl, u0, v0 + run_v, wide, dv - run_v, paint_id)
							run_v = -1
						if has == bits:
							continue
						claimed[key] = prev | bits
						var free := bits & ~prev
						var in_run := false
						var run_start := 0
						for bit in range(from, to):
							if (free & (1 << bit)) != 0:
								if not in_run:
									run_start = w0 * WORD + bit - FAR
									in_run = true
							elif in_run:
								loose.add_raw(face, pl, run_start, v0 + dv, w0 * WORD + bit - FAR - run_start, 1, paint_id)
								in_run = false
						if in_run:
							loose.add_raw(face, pl, run_start, v0 + dv, u0 + wide - run_start, 1, paint_id)
					if run_v >= 0:
						loose.add_raw(face, pl, u0, v0 + run_v, wide, high - run_v, paint_id)
					continue
				var any_claimed := false
				var all_claimed := true
				for word in range(w0, w1 + 1):
					var from := maxi(low - word * WORD, 0)
					var bits := (1 << mini(end - word * WORD, WORD)) - (1 << from)
					for v in range(first, first + high):
						var has: int = claimed.get((plane_key + v) * 256 + word, 0) & bits
						if has != 0:
							any_claimed = true
						if has != bits:
							all_claimed = false
					if any_claimed and not all_claimed:
						break
				if all_claimed:
					continue
				if not any_claimed:
					for word in range(w0, w1 + 1):
						var from := maxi(low - word * WORD, 0)
						var bits := (1 << mini(end - word * WORD, WORD)) - (1 << from)
						for v in range(first, first + high):
							var key := (plane_key + v) * 256 + word
							claimed[key] = claimed.get(key, 0) | bits
					loose.add_raw(face, pl, u0, v0, wide, high, paint_id)
					continue
				for dv in high:
					var v := first + dv
					var in_run := false
					var run_start := 0
					for word in range(w0, w1 + 1):
						var from := maxi(low - word * WORD, 0)
						var to := mini(end - word * WORD, WORD)
						var bits := (1 << to) - (1 << from)
						var key := (plane_key + v) * 256 + word
						var prev: int = claimed.get(key, 0)
						var free := bits & ~prev
						if free == 0:
							if in_run:
								var run_end := word * WORD + from - FAR
								loose.add_raw(face, pl, run_start, v0 + dv, run_end - run_start, 1, paint_id)
								in_run = false
							continue
						claimed[key] = prev | bits
						if free == bits:
							if not in_run:
								run_start = word * WORD + from - FAR
								in_run = true
							continue
						for bit in range(from, to):
							if (free & (1 << bit)) != 0:
								if not in_run:
									run_start = word * WORD + bit - FAR
									in_run = true
							elif in_run:
								var run_end := word * WORD + bit - FAR
								loose.add_raw(face, pl, run_start, v0 + dv, run_end - run_start, 1, paint_id)
								in_run = false
					if in_run:
						loose.add_raw(face, pl, run_start, v0 + dv, u0 + wide - run_start, 1, paint_id)
	var joined := loose.joined()
	for at in range(0, joined.size(), 7):
		sheets[joined[at]].add(joined, at, Vector3i.ZERO, paints[joined[at + 6]], _catalog.unit)


## Paints for a joined outside: every voxel face is unique on its plane, so all lie at proud = 0.0
## with a hair of `lap` to close T-junctions.
static func _mixed_joined(placement: Array, look_: Dictionary, tint: Dictionary, paints: Array[Array], known: Dictionary, lap: float) -> PackedInt32Array:
	var from: String = _where[placement[0]]
	var keys: Array = _keys[from]
	var found := PackedInt32Array()
	found.resize(keys.size())
	found.fill(-1)
	var numbers := _part(placement[0])
	for at in range(6, numbers.size(), 7):
		var index := numbers[at]
		if found[index] >= 0:
			continue
		var colour: Array = _colour(look_, tint, keys[index], placement[3], placement[5])
		var paint := [colour[0], colour[1], 0.0, lap]
		if not known.has(paint):
			known[paint] = paints.size()
			paints.append(paint)
		found[index] = known[paint]
	return found


## For each key of a placement's file, which of `paints` it is, [Color, glow, how far out, lap]; -1 if unused.
static func _mixed(placement: Array, look_: Dictionary, tint: Dictionary, paints: Array[Array], known: Dictionary) -> PackedInt32Array:
	var from: String = _where[placement[0]]
	var keys: Array = _keys[from]
	var proud := float(_catalog.layers[placement[4]]) / 16.0
	var found := PackedInt32Array()
	found.resize(keys.size())
	found.fill(-1)
	var numbers := _part(placement[0])
	for at in range(6, numbers.size(), 7):
		var index := numbers[at]
		if found[index] >= 0:
			continue
		var colour: Array = _colour(look_, tint, keys[index], placement[3], placement[5])
		var paint := [colour[0], colour[1], proud + DARKER * (1.0 - colour[0].get_luminance()), proud + DARKER + LAP]
		if not known.has(paint):
			known[paint] = paints.size()
			paints.append(paint)
		found[index] = known[paint]
	return found


## The material for a paint, [Color, glow], or for what does not glow where it is empty.
static func paint_of(paint: Array) -> StandardMaterial3D:
	if paint.is_empty():
		return _material()
	if not _glowing.has(paint):
		var made := _material().duplicate() as StandardMaterial3D
		made.emission_enabled = true
		made.emission = paint[0]
		made.emission_energy_multiplier = paint[1]
		_glowing[paint] = made
	return _glowing[paint]


static func _material() -> StandardMaterial3D:
	if _matte == null:
		_matte = StandardMaterial3D.new()
		_matte.vertex_color_use_as_albedo = true
		_matte.vertex_color_is_srgb = true
		_matte.roughness = MATTE_ROUGHNESS
		_matte.metallic_specular = 0.05
		_matte.specular_mode = BaseMaterial3D.SPECULAR_DISABLED
	return _matte


static func _read(file: String) -> Dictionary:
	return JSON.parse_string(FileAccess.get_file_as_string(FOLDER + file))
