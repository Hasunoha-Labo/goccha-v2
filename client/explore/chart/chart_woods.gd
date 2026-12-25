extends Node3D
## The trees of a floor for the map of known land, kept in squares, which are made as the map comes
## to them. Every tree the land has is in them: chart_trees.gdshader draws those on the map alone.

const Land := preload("res://explore/chart/chart_land.gd")
const Models := preload("res://explore/chart/chart_models.gd")
const PAINT := preload("res://explore/chart/chart_trees.gdshader")
## A square's side in cells.
const SIDE := 32
## Of so many trees one is broad.
const BROAD := 0.38

var paint := ShaderMaterial.new()
var land: Land
var _squares := {}
## The lots its trees have drawn, by their number.
var _lots := {}


func _init() -> void:
	paint.shader = PAINT


func turn_to(ground: Land) -> void:
	if land == ground:
		return
	land = ground
	_squares.clear()
	_lots.clear()
	for child in get_children():
		child.free()


## Makes the squares of `view` that are missing, the middle ones first, until `deadline` [µs]. Whether all are there.
func grow(view: Rect2, deadline: int) -> bool:
	var missing: Array[Vector2i] = []
	for square in _within(view):
		if not _squares.has(square):
			missing.append(square)
	var middle := view.get_center() / SIDE - Vector2.ONE * 0.5
	missing.sort_custom(func(a: Vector2i, b: Vector2i) -> bool: return middle.distance_squared_to(a) < middle.distance_squared_to(b))
	for square in missing:
		_make(square)
		if Time.get_ticks_usec() > deadline:
			return square == missing[-1]
	return true


## Of the trees in `view` that share, inside `box`, the whole of which the shader may put them. Whether a tree
## is one of them hangs on nothing but its cell: a share of their number would tell how many more there are.
func show_only(view: Rect2, share: float, box: AABB) -> void:
	var within := {}
	for square in _within(view):
		within[square] = true
	for square: Vector2i in _squares:
		for wood: MultiMeshInstance3D in _squares[square]:
			wood.visible = within.has(square)
			if wood.visible:
				wood.multimesh.visible_instance_count = _lots[wood].bsearch(share, false)
				wood.custom_aabb = box


func _within(view: Rect2) -> Array[Vector2i]:
	var found: Array[Vector2i] = []
	# None but where some of the land may be on the map.
	view = view.intersection(Rect2(land.bounds))
	if not view.has_area():
		return found
	var low := Vector2i((view.position / SIDE).floor())
	var high := Vector2i((view.end / SIDE).ceil())
	for y in range(low.y, high.y):
		for x in range(low.x, high.x):
			found.append(Vector2i(x, y))
	return found


func _make(square: Vector2i) -> void:
	var trees: Array[Array] = [[], []]
	for cell in land.trees_in(Rect2i(square * SIDE, Vector2i.ONE * SIDE)):
		trees[int(_chance(cell + Vector2i(211, 211)) < BROAD)].append([_chance(cell + Vector2i(911, 911)), cell])
	_squares[square] = []
	for form in 2:
		if trees[form].is_empty():
			continue
		# In an order that has nothing to do with where they stand, so that a few of them still are a wood.
		trees[form].sort()
		var many := MultiMesh.new()
		many.transform_format = MultiMesh.TRANSFORM_3D
		many.mesh = Models.trees()[form]
		many.instance_count = trees[form].size()
		for i in trees[form].size():
			var cell: Vector2i = trees[form][i][1]
			many.set_instance_transform(i, Transform3D(Basis.IDENTITY, Vector3(cell.x + 0.5, 0.0, cell.y + 0.5)))
		var wood := MultiMeshInstance3D.new()
		wood.multimesh = many
		wood.material_override = paint
		wood.hide()
		add_child(wood)
		_squares[square].append(wood)
		_lots[wood] = PackedFloat32Array(trees[form].map(func(tree: Array) -> float: return tree[0]))


## As chance() of chart_ground.gdshaderinc.
static func _chance(cell: Vector2i) -> float:
	var h := (cell.x * 374761393 + cell.y * 668265263) & 0xffffffff
	h = ((h ^ (h >> 13)) * 1274126177) & 0xffffffff
	return ((h ^ (h >> 16)) & 1023) / 1023.0
