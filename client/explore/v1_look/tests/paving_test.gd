extends SceneTree
## How paving lies, over drawn-up layouts of streets, lanes, roads and water.

const Kit := preload("res://explore/v1_look/kit.gd")
const Paving := preload("res://explore/v1_look/paving.gd")
const Runner := preload("res://explore/tests/case_runner.gd")
const SIDE := 24
const NAMES := ["grass", "road", "dirt", "water", "rock", "stone", "cartway", "footway", "unknown"]
const LAYOUTS := 40

var _rng := RandomNumberGenerator.new()


func _initialize() -> void:
	_rng.seed = 240
	Runner.run(self, [_strips, _what_lies_beside, _seams, _floors], func() -> void: pass,
			func(n: int) -> String: return "paving: %d cases" % n)


func _filled(name: String) -> Dictionary:
	var ground := {}
	for x in SIDE:
		for y in SIDE:
			ground[Vector2i(x, y)] = name
	return ground


## A few strips of any ground and width over each other, some with a footway on both sides.
func _layout() -> Dictionary:
	var ground := _filled("grass")
	for i in _rng.randi_range(2, 6):
		var name: String = NAMES[_rng.randi_range(1, NAMES.size() - 1)] if i % 2 else "cartway"
		var wide := _rng.randi_range(1, 4)
		var from := _rng.randi_range(0, SIDE - wide)
		var ends := [_rng.randi_range(0, SIDE), _rng.randi_range(0, SIDE)]
		var beside := _rng.randi_range(0, 2) if name == "cartway" else 0
		var lying := _rng.randf() < 0.5
		for along in range(ends.min(), ends.max()):
			for across in range(from - beside, from + wide + beside):
				var cell := Vector2i(along, across) if lying else Vector2i(across, along)
				var edge := across < from or across >= from + wide
				if ground.has(cell) and not (edge and ground[cell] == "cartway"):
					ground[cell] = "footway" if edge else name
	return ground


func _lie(ground: Dictionary, cell: Vector2i) -> PackedByteArray:
	return Paving.lie(func(by: Vector2i) -> String: return ground.get(cell + by, ""))


func _strips() -> String:
	for wide in range(1, 6):
		for beside in 3:
			for turned in 2:
				var ground := _filled("grass")
				for along in SIDE:
					for across in range(8 - beside, 8 + wide + beside):
						var cell := Vector2i(across, along) if turned else Vector2i(along, across)
						ground[cell] = "cartway" if across >= 8 and across < 8 + wide else "footway"
				for across in range(8 - beside, 8 + wide + beside):
					var lies := _lie(ground, Vector2i(across, 12) if turned else Vector2i(12, across))
					var what := "%d wide with %d beside, turned %d, at %d: %s" % [wide, beside, turned, across, lies]
					if lies[1] != turned:
						return "laid across its way: " + what
					if (lies[3] == 1) != (wide == 3 and beside == 0 and across == 9):
						return "a gutter along the middle: " + what
	return ""


func _what_lies_beside() -> String:
	var seen := [0, 0]
	for n in LAYOUTS:
		var ground := _layout()
		for cell: Vector2i in ground:
			if ground[cell] not in ["cartway", "footway"]:
				continue
			var lies := _lie(ground, cell)
			if lies[0] != (1 if ground[cell] == "cartway" else 2):
				return "kind %d of %s" % [lies[0], ground[cell]]
			for i in 4:
				var beside: String = ground.get(cell + Paving.SIDES[i], "")
				var kerb: bool = [ground[cell], beside] in [["cartway", "footway"], ["footway", "cartway"]]
				var open := beside in ["grass", "dirt", "water", "rock", "stone"]
				if bool(lies[2] >> i & 1) != kerb or bool(lies[2] >> i & 16) != open:
					return "%s beside %s has the sides %d" % [ground[cell], beside, lies[2]]
				seen[0] += int(kerb)
				seen[1] += int(open)
	return "" if seen.min() > 100 else "too little drawn up: %s" % [seen]


## What a chunk over `bounds` says of each paved cell, and where its kerbs stand.
func _drawn(ground: Dictionary, high: PackedByteArray, bounds: Rect2i, below := false) -> Dictionary:
	var rect := bounds.grow(1 if below else Kit.HALO).intersection(Rect2i(0, 0, SIDE, SIDE))
	var data := {"origin": rect.position, "size": rect.size, "ground": PackedByteArray(), "heights": PackedByteArray(),
			"ground_names": PackedStringArray(NAMES), "natural": PackedByteArray(), "natural_names": PackedStringArray([""])}
	for y in range(rect.position.y, rect.end.y + 1):
		for x in range(rect.position.x, rect.end.x + 1):
			data.heights.append(high[y * (SIDE + 1) + x])
			if x < rect.end.x and y < rect.end.y:
				data.ground.append(NAMES.find(ground[Vector2i(x, y)]))
	data.natural.resize(data.ground.size())
	var batches := {}
	var grid := Kit.Grid.new(data, 0.3)
	grid.ridges = not below
	var mesh := grid.build(bounds, batches)
	var found := {}
	if mesh.surface_get_format(0) & Mesh.ARRAY_FORMAT_CUSTOM0:
		var arrays := mesh.surface_get_arrays(0)
		var order: PackedInt32Array = arrays[Mesh.ARRAY_INDEX]
		for t in range(0, order.size(), 3):
			var lies := PackedByteArray()
			var middle := Vector3.ZERO
			for i in 3:
				var told: PackedByteArray = arrays[Mesh.ARRAY_CUSTOM0].slice(order[t + i] * 4, order[t + i] * 4 + 4)
				var place: Vector3 = arrays[Mesh.ARRAY_VERTEX][order[t + i]]
				var corner := told[3] >> 1
				var within := Vector2(0.5, 0.5) if corner == 4 else Vector2(corner & 1, corner >> 1)
				if told[0] > 0 and Vector2(fposmod(place.x - within.x, 1), fposmod(place.z - within.y, 1)) != Vector2.ZERO:
					return {"failure": "%s is told to be corner %d" % [place, corner]}
				told[3] &= 1
				if i > 0 and told != lies:
					return {"failure": "a triangle blends how two cells lie"}
				lies = told
				middle += place / 3.0
			var cell := Vector2i(floori(middle.x), floori(middle.z)) + bounds.position
			if not below and (lies[0] > 0) != (ground[cell] in ["cartway", "footway"]):
				return {"failure": "%s is drawn as paving %d" % [ground[cell], lies[0]]}
			if lies[0] > 0:
				found[cell] = lies
	for kerb: Mesh in grid.kerbs:
		for place: Transform3D in batches[kerb]:
			var at := place.translated(Vector3(bounds.position.x, 0, bounds.position.y))
			# Its foot runs along the ground's own edge, whose ends lie on the land's corners.
			for end: float in [-0.5, 0.5]:
				var foot := at * Vector3(end, 0, 0)
				var corner := Vector2i(roundi(foot.x), roundi(foot.z))
				if absf(foot.y - high[corner.y * (SIDE + 1) + corner.x] * 0.3) > 0.005 or Vector2(corner).distance_to(Vector2(foot.x, foot.z)) > 0.001:
					return {"failure": "a kerb ends at %s, off the ground" % foot}
			var stands := Vector2i((at * Vector3(0, 0, 0.1)).x, (at * Vector3(0, 0, 0.1)).z)
			if ground[stands] != "footway":
				return {"failure": "a kerb stands on %s" % ground[stands]}
			found[[at.origin.snappedf(0.001), stands]] = kerb
	return found


func _seams() -> String:
	var kerbs := 0
	for n in LAYOUTS:
		var ground := _layout()
		var high := PackedByteArray()
		for i in (SIDE + 1) ** 2:
			high.append(i / (SIDE + 1) / 5 + i % (SIDE + 1) / 7)
		var whole := _drawn(ground, high, Rect2i(0, 0, SIDE, SIDE))
		if whole.has("failure"):
			return whole.failure
		var at := _rng.randi_range(1, SIDE - 1)
		for parts: Array in [[Rect2i(0, 0, at, SIDE), Rect2i(at, 0, SIDE - at, SIDE)], [Rect2i(0, 0, SIDE, at), Rect2i(0, at, SIDE, SIDE - at)]]:
			var split := {}
			for part: Rect2i in parts:
				split.merge(_drawn(ground, high, part))
			if split != whole:
				var odd := (split.keys() + whole.keys()).filter(func(key: Variant) -> bool: return split.get(key) != whole.get(key))
				return "layout %d parted at %d lies otherwise at %s" % [n, at, odd]
		for cell: Vector2i in ground:
			var paved: bool = ground[cell] in ["cartway", "footway"]
			if whole.has(cell) != paved or paved and whole[cell] != _lie(ground, cell):
				return "%s at %s is drawn as %s" % [ground[cell], cell, whole.get(cell)]
		kerbs += whole.keys().filter(func(key: Variant) -> bool: return key is Array).size()
	return "" if kerbs > 100 else "only %d kerbs drawn" % kerbs


## Below ground a laid floor ends where it meets the earth, on the same sides for both, whichever
## chunk draws them; away from there nothing is set apart.
func _floors() -> String:
	var high := PackedByteArray()
	high.resize((SIDE + 1) ** 2)
	var met := 0
	for n in LAYOUTS:
		var ground := {}
		for x in SIDE:
			for y in SIDE:
				ground[Vector2i(x, y)] = "rock"
		for i in 9:
			var room := Rect2i(_rng.randi_range(0, 18), _rng.randi_range(0, 18), _rng.randi_range(1, 9), _rng.randi_range(1, 9))
			var name: String = ["stone", "dirt", "stone", "dirt", "unknown"][i % 5]
			for cell: Vector2i in ground:
				if room.has_point(cell):
					ground[cell] = name
		var whole := _drawn(ground, high, Rect2i(0, 0, SIDE, SIDE), true)
		if whole.has("failure"):
			return whole.failure
		for cell: Vector2i in ground:
			var other: String = {"stone": "dirt", "dirt": "stone"}.get(ground[cell], "none")
			var sides := 0
			for i in 4:
				sides |= int(ground.get(cell + Paving.SIDES[i], "") == other) << i
			var touches := false
			for x in range(-1, 2):
				for y in range(-1, 2):
					touches = touches or ground.get(cell + Vector2i(x, y), "") == other
			var wanted: Variant = PackedByteArray([3 if other == "dirt" else 4, 0, sides, 0]) if touches else null
			if whole.get(cell) != wanted:
				return "%s at %s is told %s, not %s" % [ground[cell], cell, whole.get(cell), wanted]
			met += int(touches)
		var at := _rng.randi_range(1, SIDE - 1)
		var split := _drawn(ground, high, Rect2i(0, 0, at, SIDE), true)
		split.merge(_drawn(ground, high, Rect2i(at, 0, SIDE - at, SIDE), true))
		if split != whole:
			return "a floor parted at %d lies otherwise" % at
		for cell: Vector2i in _drawn(ground, high, Rect2i(0, 0, SIDE, SIDE)):
			return "bare rock above ground is laid at %s" % cell
	return "" if met > 500 else "only %d cells where the two meet" % met
