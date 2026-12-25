extends RefCounted
## The walls a view draws below ground, as world triangles by cell: the meshes of its chunks,
## put through what cave/wall.gdshaderinc and wall_melt.gdshaderinc do with the texture they
## read. It asks nothing of the field or of the pointer. cave_shape_shot.gd holds these
## triangles against the pixels the real shaders draw.

const SeeThrough := preload("res://explore/see_through/see_through.gd")
const Look := preload("res://explore/cave/cave_look.gd")
const Walls := preload("res://explore/cave/cave_walls.gd")
## Pieces an upper part on its way is cut into along each edge, to tell where it still shows.
const CUTS := 4


## {cell: PackedVector3Array}, three points a triangle. Of an upper part on its way, what shows
## by at least half. `whole` gives every wall its full height instead, as if none were lowered.
static func faces(view: Node3D, whole := false) -> Dictionary:
	var veil := veil_of(view)
	var found := read(view, whole)
	for cell: Vector2i in found.upper:
		var up: PackedVector3Array = found.upper[cell]
		for t in range(0, up.size(), 3):
			found.solid[cell].append_array(_showing(veil, up.slice(t, t + 3), _gone(veil, cell, 0.0)))
	return found.solid


## The picture last given to the texture: the dummy renderer keeps no update to read back.
static func veil_of(view: Node3D) -> Image:
	return view.terrain.cave.field._image


## {solid, upper}, each {cell: PackedVector3Array}: walls that stand with the feet of those that
## do not, and the upper parts of the latter, uncut.
static func read(view: Node3D, whole := false) -> Dictionary:
	var veil := veil_of(view)
	var walls: RefCounted = view.terrain.cave.walls
	var found := {}
	var upper := {}
	for chunk: Node3D in view.terrain.get_children():
		var node := chunk.get_node_or_null("Walls") as MeshInstance3D
		if node == null:
			continue
		var arrays := node.mesh.surface_get_arrays(0)
		var points: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
		var normals: PackedVector3Array = arrays[Mesh.ARRAY_NORMAL]
		var cells: PackedVector2Array = arrays[Mesh.ARRAY_TEX_UV]
		var sides: PackedVector2Array = arrays[Mesh.ARRAY_TEX_UV2]
		var order: PackedInt32Array = arrays[Mesh.ARRAY_INDEX]
		for t in range(0, order.size(), 3):
			var i := order[t]
			var cell := Vector2i(cells[i])
			var gone := 0.0 if whole else _gone(veil, cell, 0.0)
			if not found.has(cell):
				found[cell] = PackedVector3Array()
			var corner := [node.global_transform * points[i], node.global_transform * points[order[t + 1]],
				node.global_transform * points[order[t + 2]]]
			if Walls.stays(sides[i].x, normals[i], points[i].y - sides[i].y, gone > 0.0, walls._rock != null, walls.low()):
				for point: Vector3 in corner:
					found[cell].append(_placed(point, sides[i].y, gone > 0.0, walls))
			if sides[i].x == 0.0 and gone > 0.0:
				if not upper.has(cell):
					upper[cell] = PackedVector3Array()
				for point: Vector3 in corner:
					upper[cell].append(_placed(point, sides[i].y, false, walls))
	return {"solid": found, "upper": upper}


## The cells whose wall is low or on its way.
static func low_cells(view: Node3D) -> Array:
	var veil := veil_of(view)
	var found := []
	for y in veil.get_height():
		for x in veil.get_width():
			if _gone(veil, Vector2i(x, y), 0.0) > 0.0:
				found.append(Vector2i(x, y))
	found.sort()
	return found


static func joined(by_cell: Dictionary) -> PackedVector3Array:
	var out := PackedVector3Array()
	for cell: Vector2i in by_cell:
		out.append_array(by_cell[cell])
	return out


static func _placed(point: Vector3, ground: float, cut: bool, walls: RefCounted) -> Vector3:
	var rock: bool = walls._rock != null
	var height := point.y - ground
	if cut:
		height = Walls.lowered(height, rock, walls.low())
	var from := Vector3(point.x, ground + height, point.z)
	return from if rock else from + Walls.stray(from, height, Look.JAG)


static func _gone(veil: Image, cell: Vector2i, other: float) -> float:
	if not Rect2i(Vector2i.ZERO, veil.get_size()).has_point(cell):
		return other
	var texel := veil.get_pixelv(cell)
	return texel.g if texel.b > 0.5 else other


static func _showing(veil: Image, corner: PackedVector3Array, gone: float) -> PackedVector3Array:
	var out := PackedVector3Array()
	var at := func(i: int, j: int) -> Vector3:
		return corner[0] + (corner[1] - corner[0]) * i / CUTS + (corner[2] - corner[0]) * j / CUTS
	for i in CUTS:
		for j in CUTS - i:
			for piece: Array in [[at.call(i, j), at.call(i + 1, j), at.call(i, j + 1)],
					[at.call(i + 1, j), at.call(i + 1, j + 1), at.call(i, j + 1)]].slice(0, 2 if i + j < CUTS - 1 else 1):
				var middle: Vector3 = (piece[0] + piece[1] + piece[2]) / 3.0
				if _upper(veil, middle, gone) >= 0.5:
					out.append_array(PackedVector3Array(piece))
	return out


## How much shows at `point` of the upper part in `cell`.
static func shows(veil: Image, cell: Vector2i, point: Vector3) -> float:
	return _upper(veil, point, _gone(veil, cell, 0.0))


static func _upper(veil: Image, point: Vector3, gone: float) -> float:
	var level := 0.0
	var walls := 0.0
	var at := Vector2(point.x, point.z) - Vector2(0.5, 0.5)
	for corner: Vector2 in [Vector2.ZERO, Vector2.RIGHT, Vector2.DOWN, Vector2.ONE]:
		var cell := at.floor() + corner
		var near := Vector2.ONE - (at - cell).abs()
		var texel := veil.get_pixelv(Vector2i(cell).clamp(Vector2i.ZERO, veil.get_size() - Vector2i.ONE))
		level += near.x * near.y * texel.g
		walls += near.x * near.y * texel.b
	return lerpf(1.0, SeeThrough.REST, smoothstep(0.05, 0.95, minf(gone, 2.0 * level / maxf(walls, 0.004) - gone)))
