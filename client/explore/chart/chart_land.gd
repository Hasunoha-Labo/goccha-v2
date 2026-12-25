extends RefCounted
## What the map of known land may show of the floor the character is on: the ground they have
## seen and, around it, the land known from afar, whose shape alone is public. Kept as one byte
## a cell, from which chart_ground.gdshader makes the model. Nothing hidden ever gets in here.

## How far around the land seen the shape of the land is on the map [cells] (owner decision, #115).
const REACH := 64
## What is kept of a cell seen, by the feature on it, as the bridge's known_features() numbers
## them; 0 is a cell never seen.
const FEATURES := {"": 1, "tree": 2, "house": 3, "fence": 4, "stones": 5, "landmark": 6, "pillar": 7, "entrance": 8, "opening": 9, "shaft": 10, "cave_mouth": 11}
## How the model treats a ground (chart_ground.gdshader): as nothing but its colour, as a way or water,
## which never break up in a wide view, as grass, whose colour thins out, or not at all.
enum Look {PLAIN, WAY, WATER, MEADOW, BARE}
## Every ground the world's terrain names: its look, its colour in the game made light enough for a
## map, and what it looks like as long as it was not seen, where that is something else. Paving
## would tell of a town nobody has been to, so from afar it is a road.
const GROUNDS := {
	"grass": [Look.MEADOW, Color("6d9146")], "road": [Look.WAY, Color("d9b274")],
	"dirt": [Look.PLAIN, Color("a97d50")], "water": [Look.WATER, Color("3f93cf")],
	"rock": [Look.PLAIN, Color("948c80")], "stone": [Look.PLAIN, Color("a39a8b")],
	"cartway": [Look.WAY, Color("a99d8b"), "road"], "footway": [Look.WAY, Color("b9ad98"), "road"],
	"unknown": [Look.BARE, Color.BLACK],
}
## The same for what grows on it, of which the picture has trees alone.
const NATURAL := ["", "tree"]
## Cells the world gives of its land at a time.
const PIECE := 128
const LAYERS: Array[StringName] = [&"ground", &"natural", &"known", &"near", &"share", &"relief"]
## How much was seen is kept by squares of so many cells.
const SQUARE := 16
## The heights are kept by squares of so many, each with the sum of the heights told of at some of its
## cells and with how many those are.
const HILL := 8
const WEIGHED: Array[Vector2i] = [Vector2i(2, 2), Vector2i(6, 2), Vector2i(2, 6), Vector2i(6, 6)]
## What a place seen from afar weighs beside land the character was near to.
const HARDLY := 0.01

static var _halves := _disc()

var size := Vector2i.ZERO
## The layers for the shader, once they were asked for.
var textures := {}
## What the bytes in them mean, for the shader too: the world numbers its grounds as it likes.
var legend := {}
## Counts the times they changed.
var version := 0
## Holds all that is on the map, as of the last make() [cells].
var bounds := Rect2i()
## Whether it is a floor below ground, as of the last make().
var below := false
var _known := PackedByteArray()
var _near: Image
var _share: Image
var _relief: Image
## The same for the height of a model in the tray.
var _sums := PackedFloat32Array()
var _counts := PackedFloat32Array()
var _hills := Vector2i.ZERO
## The bytes of the layers the world tells of, by their names.
var _told := {}
var _water := -1
## Indices of the cells seen since the layers were last made.
var _fresh := PackedInt32Array()
## Indices of cells already counted in `_share` that were only noticed from afar and are now seen close by.
var _promoted := PackedInt32Array()
## Indices of cells only ever noticed from afar, which open no land around them.
var _afar := {}
var _stale := false
## Whether all that was known before is in it, which a journey gone on with does not tell at once.
var _whole := false


## Another floor, of which nothing is known yet.
func begin(area: Vector2i) -> void:
	size = area
	_known = PackedByteArray()
	_known.resize(size.x * size.y)
	_near = Image.create_empty(size.x, size.y, false, Image.FORMAT_R8)
	_share = Image.create_empty(ceili(size.x / float(SQUARE)), ceili(size.y / float(SQUARE)), false, Image.FORMAT_R8)
	_hills = Vector2i(ceili(size.x / float(HILL)), ceili(size.y / float(HILL)))
	_relief = Image.create_empty(_hills.x, _hills.y, false, Image.FORMAT_RGH)
	_sums = PackedFloat32Array()
	_sums.resize(_hills.x * _hills.y)
	_counts = _sums.duplicate()
	_fresh.clear()
	_promoted.clear()
	_afar.clear()
	_told = {}
	textures = {}
	bounds = Rect2i()
	_stale = true
	_whole = false


## Takes the land entries that changed, as port.observe() gives them.
func learn(changed: Dictionary) -> void:
	for cell: Vector2i in changed:
		var i := cell.y * size.x + cell.x
		var entry: Dictionary = changed[cell]
		var kind: int = FEATURES[entry.feature]
		var was_afar: bool = _afar.has(i)
		var afar: bool = entry.afar if entry.has("afar") else (not entry.has("ground") and kind == FEATURES.landmark)
		if _known[i] != 0 and not was_afar:
			afar = false
		if _known[i] == kind and was_afar == afar:
			continue
		if _known[i] == 0:
			_fresh.append(i)
		elif was_afar and not afar:
			_promoted.append(i)
		if afar:
			_afar[i] = true
		else:
			_afar.erase(i)
		_known[i] = kind
		_stale = true


func seen(cell: Vector2i) -> bool:
	return _inside(cell) and _known[cell.y * size.x + cell.x] != 0


## Whether the shape of the land is on the map at `cell`, as of the last make().
func shown(cell: Vector2i) -> bool:
	return seen(cell) or _inside(cell) and _near.get_pixelv(cell).r > 0.5


## The cells of an area on which a tree grows, on the map or not.
func trees_in(area: Rect2i) -> Array[Vector2i]:
	var found: Array[Vector2i] = []
	area = area.intersection(Rect2i(Vector2i.ZERO, size))
	var natural: PackedByteArray = _told.natural
	for y in range(area.position.y, area.end.y):
		var end := y * size.x + area.end.x
		var i := natural.find(legend[&"tree"], y * size.x + area.position.x)
		while i >= 0 and i < end:
			found.append(Vector2i(i % size.x, y))
			i = natural.find(legend[&"tree"], i + 1)
	return found


func is_water(cell: Vector2i) -> bool:
	return _inside(cell) and _told.ground[cell.y * size.x + cell.x] == _water


## The height at a point in the world's steps, evened out over the land around it that is on the map,
## as chart_ground.gdshaderinc has it.
func height(at: Vector2) -> float:
	at = at / HILL - Vector2.ONE * 0.5
	var corner := at.floor()
	var x := _weights(at.x - corner.x)
	var y := _weights(at.y - corner.y)
	var sum := 0.0
	var count := 0.0
	for down in 4:
		var row := clampi(int(corner.y) + down - 1, 0, _hills.y - 1) * _hills.x
		for along in 4:
			var i := row + clampi(int(corner.x) + along - 1, 0, _hills.x - 1)
			var weight := x[along] * y[down]
			sum += _sums[i] * weight
			count += _counts[i] * weight
	return sum / count if count > 0.0 else 0.0


static func _weights(f: float) -> Vector4:
	return Vector4((1.0 - f) ** 3, 4.0 - 6.0 * f * f + 3.0 * f ** 3, 4.0 - 6.0 * (1.0 - f) ** 2 + 3.0 * (1.0 - f) ** 3, f ** 3) / 6.0


## The height the land on the map has around a point, nearer land counting for more, and how far it
## strays from that. Moving on by a little changes them by a little. Nothing off the map has a part in it.
func level_round(at: Vector2, reach: float) -> Vector2:
	var sum := 0.0
	var squares := 0.0
	var weights := 0.0
	var low := Vector2i(((at - Vector2.ONE * reach) / HILL).ceil()).max(Vector2i.ZERO)
	var high := Vector2i(((at + Vector2.ONE * reach) / HILL).floor()).min(_hills - Vector2i.ONE)
	for y in range((low.y + 1) & ~1, high.y + 1, 2):
		for x in range((low.x + 1) & ~1, high.x + 1, 2):
			var i := y * _hills.x + x
			if _counts[i] < 1.0:
				continue
			var weight := maxf(1.0 - at.distance_squared_to((Vector2(x, y) + Vector2.ONE * 0.5) * HILL) / (reach * reach), 0.0)
			weight *= weight
			var here := _sums[i] / _counts[i]
			sum += here * weight
			squares += here * here * weight
			weights += weight
	if weights == 0.0:
		return Vector2(height(at), 0.0)
	return Vector2(sum / weights, sqrt(maxf(squares / weights - (sum / weights) ** 2, 0.0)))


## The run of open cells a flight of steps takes from the cell it begins at, the nearest first.
func openings_from(cell: Vector2i) -> Array[Vector2i]:
	var run: Array[Vector2i] = []
	for towards: Vector2i in [Vector2i.RIGHT, Vector2i.LEFT, Vector2i.DOWN, Vector2i.UP]:
		var at := cell + towards
		while _inside(at) and _known[at.y * size.x + at.x] == FEATURES.opening:
			run.append(at)
			at += towards
		if not run.is_empty():
			break
	return run


func _inside(cell: Vector2i) -> bool:
	return Rect2i(Vector2i.ZERO, size).has_point(cell)


## Brings the layers up to date with what was learnt.
func make(port: RefCounted) -> void:
	if not _stale:
		return
	if not _whole:
		_whole = true
		var known: Dictionary = port.known_features()
		if not known.is_empty():
			_known = known.features
			_fresh = known.cells
			_promoted.clear()
			_afar.clear()
			for i: int in known.get("afar", PackedInt32Array()):
				_afar[i] = true
	_stale = false
	version += 1
	below = port.is_below()
	# Below ground the world tells the ground of a cell only once it was seen.
	if textures.is_empty() or port.is_below():
		_read(port)
	var changed := _widen(0 if port.is_below() else REACH)
	# There what lies around is not told either.
	if port.is_below():
		_fresh.clear()
		_promoted.clear()
	else:
		_spread()
		_weigh(changed)
	_put(&"known", Image.create_from_data(size.x, size.y, false, Image.FORMAT_R8, _known))
	_put(&"near", _near)
	_put(&"share", _share)
	_put(&"relief", _relief)


## Counts the cells seen since, and takes them into the bounds with what lies `around` them, which is what it returns.
func _widen(around: int) -> Rect2i:
	if _fresh.is_empty() and _promoted.is_empty():
		return Rect2i()
	var low := size
	var high := Vector2i.ZERO
	var any_near := false
	for i in _fresh:
		var cell := Vector2i(i % size.x, i / size.x)
		var square := cell / SQUARE
		_share.set_pixelv(square, Color8(mini(_share.get_pixelv(square).r8 + 1, 255), 0, 0))
		if _afar.has(i):
			var one := Rect2i(cell, Vector2i.ONE)
			bounds = bounds.merge(one) if bounds.has_area() else one
		else:
			low = low.min(cell)
			high = high.max(cell)
			any_near = true
	for i in _promoted:
		var cell := Vector2i(i % size.x, i / size.x)
		low = low.min(cell)
		high = high.max(cell)
		any_near = true
	if not any_near:
		return Rect2i()
	var seen_now := Rect2i(low, high - low + Vector2i.ONE).grow(around).intersection(Rect2i(Vector2i.ZERO, size))
	bounds = bounds.merge(seen_now) if bounds.has_area() else seen_now
	return seen_now


## Weighs the heights in the squares of `area` that were not on the map as a whole before.
func _weigh(area: Rect2i) -> void:
	if not area.has_area():
		return
	var near := _near.get_data()
	var heights: PackedByteArray = _told.heights
	var high := Vector2i((Vector2(area.end) / HILL).ceil())
	for y in range(area.position.y / HILL, high.y):
		for x in range(area.position.x / HILL, high.x):
			var i := y * _hills.x + x
			if _counts[i] == WEIGHED.size():
				continue
			var sum := 0
			var count := 0
			for by in WEIGHED:
				var cell := Vector2i(x, y) * HILL + by
				if cell.x < size.x and cell.y < size.y and near[cell.y * size.x + cell.x] != 0:
					sum += heights[cell.y * (size.x + 1) + cell.x]
					count += 1
			if count > 0:
				_keep_height(i, sum, count)


func _keep_height(i: int, sum: float, count: float) -> void:
	_sums[i] = sum
	_counts[i] = count
	_relief.set_pixel(i % _hills.x, i / _hills.x, Color(sum, count, 0.0))


func _put(layer: StringName, image: Image) -> void:
	if textures.has(layer):
		textures[layer].update(image)
	else:
		textures[layer] = ImageTexture.create_from_image(image)


func _read(port: RefCounted) -> void:
	var ground := Image.create_empty(size.x, size.y, false, Image.FORMAT_R8)
	var natural := ground.duplicate()
	var heights := Image.create_empty(size.x + 1, size.y + 1, false, Image.FORMAT_R8)
	for y in range(0, size.y, PIECE):
		for x in range(0, size.x, PIECE):
			var land: Dictionary = port.terrain(Rect2i(x, y, PIECE, PIECE))
			for layer: Array in [[ground, land.ground, land.size], [natural, land.natural, land.size], [heights, land.heights, land.size + Vector2i.ONE]]:
				var piece := Image.create_from_data(layer[2].x, layer[2].y, false, Image.FORMAT_R8, layer[1])
				layer[0].blit_rect(piece, Rect2i(Vector2i.ZERO, layer[2]), land.origin)
			legend = meaning(land.ground_names, land.natural_names)
			_water = land.ground_names.find("water")
	_told.heights = heights.get_data()
	for layer: Array in [[&"ground", ground], [&"natural", natural]]:
		_told[layer[0]] = layer[1].get_data()
		_put(layer[0], layer[1])


## The shader's numbers for grounds and growth named in this order. A ground without a colour stays off it.
static func meaning(grounds: PackedStringArray, natural: PackedStringArray) -> Dictionary:
	var looks := PackedInt32Array()
	var colours := PackedVector3Array()
	var from_afar := PackedInt32Array()
	for name in grounds:
		var ground: Array = GROUNDS.get(name, GROUNDS.unknown)
		looks.append(ground[0])
		colours.append(Vector3(ground[1].r, ground[1].g, ground[1].b))
		from_afar.append(grounds.find(ground[2] if ground.size() > 2 else name))
	return {&"looks": looks, &"colours": colours, &"from_afar": from_afar, &"tree": natural.find("tree"),
		&"walls_are": grounds.find("rock"), &"soil": grounds.find("dirt")}


## The land within REACH of every cell seen close by, taken by whole runs of them. Anything only
## noticed from afar is no place the character was near to: it opens nothing around it.
func _spread() -> void:
	var cells := _fresh.duplicate()
	cells.append_array(_promoted)
	cells.sort()
	var from := -1
	var last := -1
	var between := true
	for i in cells:
		if _afar.has(i):
			var cell := Vector2i(i % size.x, i / size.x)
			var square := cell.y / HILL * _hills.x + cell.x / HILL
			if _counts[square] == 0.0:
				_keep_height(square, _told.heights[cell.y * (size.x + 1) + cell.x] * HARDLY, HARDLY)
			continue
		if from >= 0 and (i != last + 1 or i % size.x == 0):
			_spread_run(from, last, between)
			from = -1
		if from < 0:
			from = i
			between = true
		last = i
		if between:
			between = _spreads(i - size.x) and _spreads(i + size.x)
	if from >= 0:
		_spread_run(from, last, between)
	_fresh.clear()
	_promoted.clear()


func _spreads(i: int) -> bool:
	return i >= 0 and i < _known.size() and _known[i] != 0 and not _afar.has(i)


## Whatever lies above or below a run `between` two others is nearer to one of those.
func _spread_run(from: int, last: int, between: bool) -> void:
	var at := Vector2i(from % size.x, from / size.x)
	var wide := last - from + 1
	if between:
		_near.fill_rect(Rect2i(at.x - REACH, at.y, wide + REACH * 2, 1), Color.WHITE)
		return
	for down in range(-REACH, REACH + 1):
		var half := _halves[absi(down)]
		_near.fill_rect(Rect2i(at.x - half, at.y + down, wide + half * 2, 1), Color.WHITE)


## Half the width of a disc of REACH, by the rows from its middle.
static func _disc() -> PackedInt32Array:
	var halves := PackedInt32Array()
	for down in REACH + 1:
		halves.append(int(sqrt(REACH * REACH - down * down)))
	return halves
