extends RefCounted
## The walls of a floor below ground: joined bodies of rock or masonry, one mesh for each piece
## of floor. A mesh holds the walls at their full height; the shaders read from the field's
## texture which form of each to draw, so only new land builds meshes.

const Field := preload("res://explore/cave/cave_field.gd")
const Look := preload("res://explore/cave/cave_look.gd")
const SeeThrough := preload("res://explore/see_through/see_through.gd")
const Picking := preload("res://explore/v1_look/picking.gd")
const SIDES: Array[Vector2i] = [Vector2i(0, -1), Vector2i(1, 0), Vector2i(0, 1), Vector2i(-1, 0)]
## What a drawn part of a piece is called, its shader, and whether it only casts a shadow.
const PARTS := {
	"Walls": preload("res://explore/cave/wall.gdshader"),
	"Melting": preload("res://explore/cave/wall_melt_depth.gdshader"),
	"Shadow": preload("res://explore/cave/wall_shadow.gdshader"),
}
const FACES := preload("res://explore/cave/wall_melt.gdshader")
const GIVE_BACK := preload("res://explore/cave/wall_melt_open.gdshader")
## How far a corner may stray out of the mesh's bounds [m].
const STRAY := 0.1
## The top is cut finely enough between its edges that it breaks nowhere at a cell's own pace.
## A point of it keeps this far from an edge that stands back [m], and is told from the next in
## one of so many ways.
const CLEAR := 0.2
const CUTS := 4


## The body of a wall with a given neighbourhood, about the middle of its cell.
class Shape:
	var points := PackedVector3Array()
	var normals := PackedVector3Array()
	## UV2 of each point: 1 for a face towards another wall, else 0. Such a face shows where the
	## other is low, or stands further back.
	var sides := PackedVector2Array()
	var order := PackedInt32Array()


var _field: Field
var _form: Dictionary
var _materials: Dictionary[String, ShaderMaterial] = {}
var _shapes: Dictionary[int, Shape] = {}
## Height of the ground under each wall built [m].
var _ground: Dictionary[Vector2i, float] = {}
## What the pointer meets of a wall, as [standing, upper part seen through, foot], made when it
## first comes near.
var _solids: Dictionary[Vector2i, Array] = {}


## `look` is what CaveLook.walls() gives.
func _init(field: Field, look: Dictionary) -> void:
	_field = field
	_form = look.shape
	var dress := _dress.bind(look)
	for part: String in PARTS:
		var made := ShaderMaterial.new()
		made.shader = PARTS[part]
		dress.call(made)
		_materials[part] = made
	_materials.Melting = SeeThrough.passes(PARTS.Melting, FACES, GIVE_BACK, dress)


func _dress(made: ShaderMaterial, look: Dictionary) -> void:
	for uniform: String in ["side_picture", "top_picture", "side_metres", "top_metres", "side_tint", "top_tint", "grey"]:
		made.set_shader_parameter(uniform, look[uniform])
	made.set_shader_parameter("jag", _form.jag)
	made.set_shader_parameter("low", Look.LOW)
	made.set_shader_parameter("dark_from", Look.WALL_DARK_FROM)
	made.set_shader_parameter("dark_colour", Look.DARK)
	made.set_shader_parameter("veil", _field.texture)


func set_darkness(picture: Texture2D) -> void:
	for first: ShaderMaterial in _materials.values():
		var step := first
		while step != null:
			step.set_shader_parameter("darkness", picture)
			step = step.next_pass


## Builds the walls of the cells in `bounds` into `chunk`, whose origin is the first of them.
## `ground` answers the height of the ground in the middle of a cell.
func build(chunk: Node3D, bounds: Rect2i, ground: Callable) -> void:
	var points := PackedVector3Array()
	var normals := PackedVector3Array()
	var cells := PackedVector2Array()
	var sides := PackedVector2Array()
	var order := PackedInt32Array()
	for y in range(bounds.position.y, bounds.end.y):
		for x in range(bounds.position.x, bounds.end.x):
			var cell := Vector2i(x, y)
			_solids.erase(cell)
			if not _field.is_wall(cell):
				continue
			var level: float = ground.call(cell)
			_ground[cell] = level
			var shape := _shape(cell)
			var first := points.size()
			var at := Vector3(x - bounds.position.x + 0.5, level, y - bounds.position.y + 0.5)
			points.append_array(Transform3D(Basis.IDENTITY, at) * shape.points)
			normals.append_array(shape.normals)
			sides.append_array(Transform2D(0.0, Vector2(0.0, level)) * shape.sides)
			var own := PackedVector2Array()
			own.resize(shape.points.size())
			own.fill(Vector2(cell))
			cells.append_array(own)
			for i in shape.order:
				order.append(first + i)
	if order.is_empty():
		return
	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = points
	arrays[Mesh.ARRAY_NORMAL] = normals
	arrays[Mesh.ARRAY_TEX_UV] = cells
	arrays[Mesh.ARRAY_TEX_UV2] = sides
	arrays[Mesh.ARRAY_INDEX] = order
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	for part: String in PARTS:
		var node := MeshInstance3D.new()
		node.name = part
		node.mesh = mesh
		node.material_override = _materials[part]
		node.extra_cull_margin = STRAY
		node.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_SHADOWS_ONLY if part == "Shadow" \
				else GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		chunk.add_child(node)


## The wall drawn in or over `cell` that a ray meets first: {along, cell}. Corners stray over a
## cell's edge, so the walls beside it count too.
func met(cell: Vector2i, ray: Picking, from: Vector3, along: Vector3) -> Dictionary:
	var first := {"along": distance(cell, ray, from, along), "cell": cell}
	for side in Field.AROUND:
		var beside := distance(cell + side, ray, from, along)
		if beside < first.along:
			first = {"along": beside, "cell": cell + side}
	return first


## How far along a ray it meets what is drawn of the wall in `cell`, or INF. An upper part
## that is seen through counts where at least half of it shows, so at rest the ray passes it.
func distance(cell: Vector2i, ray: Picking, from: Vector3, along: Vector3) -> float:
	if not _field.is_wall(cell) or not _ground.has(cell):
		return INF
	var box := AABB(Vector3(cell.x, _ground[cell], cell.y), Vector3(1.0, Look.HEIGHT, 1.0)).grow(0.2)
	if not box.has_point(from) and box.intersects_ray(from, along) == null:
		return INF
	if not _solids.has(cell):
		_solids[cell] = [_solid(cell, 1.0, true), _solid(cell, 1.0, false), _solid(cell, Look.LOW, true)]
	var gone := _field.gone(cell)
	if gone == 0.0:
		return ray.distance(_solids[cell][0], Transform3D.IDENTITY, from, along)
	var foot := ray.distance(_solids[cell][2], Transform3D.IDENTITY, from, along)
	if gone < 1.0 or _beside_one_that_stands(cell):
		var upper := ray.distance(_solids[cell][1], Transform3D.IDENTITY, from, along)
		if upper < foot and _upper(from + along * upper, gone) >= 0.5:
			return upper
	return foot


func _beside_one_that_stands(cell: Vector2i) -> bool:
	return Field.AROUND.any(func(side: Vector2i) -> bool:
		return _field.is_wall(cell + side) and _field.gone(cell + side) < 1.0)


## wall_melt.gdshaderinc upper().
func _upper(at: Vector3, gone: float) -> float:
	var corner := Vector2i(floori(at.x - 0.5), floori(at.z - 0.5))
	var part := Vector2(at.x - 0.5, at.z - 0.5) - Vector2(corner)
	var level := 0.0
	var walls := 0.0
	for y in 2:
		for x in 2:
			var cell := corner + Vector2i(x, y)
			var weight := (part.x if x == 1 else 1.0 - part.x) * (part.y if y == 1 else 1.0 - part.y)
			level += weight * _field.gone(cell)
			walls += weight * float(_field.is_wall(cell))
	return SeeThrough.shown(minf(gone, 2.0 * level / maxf(walls, 0.004) - gone))


## The wall in `cell` as drawn, in world space, at `rise` of its height above the ground, with
## or without its faces towards other walls.
func _solid(cell: Vector2i, rise: float, shared: bool) -> ArrayMesh:
	var shape := _shape(cell)
	var at := Vector3(cell.x + 0.5, _ground[cell], cell.y + 0.5)
	var points := PackedVector3Array()
	for point in shape.points:
		point.y *= rise if point.y > 0.0 else 1.0
		points.append(at + point + stray(at + point, point.y, _form.jag))
	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = points
	var order := PackedInt32Array()
	for t in range(0, shape.order.size(), 3):
		if shared or shape.sides[shape.order[t]].x == 0.0:
			order.append_array(shape.order.slice(t, t + 3))
	arrays[Mesh.ARRAY_INDEX] = order
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	return mesh


## wall.gdshaderinc stray(), in the same 32-bit integers.
static func stray(at: Vector3, height: float, jag: float) -> Vector3:
	var q := Vector3i((at * 24.0 + Vector3.ONE * 0.37).floor())
	var n := ((q.x * 73856093) ^ (q.y * 19349663) ^ (q.z * 83492791)) & 0xffffffff
	n = ((n ^ (n >> 13)) * 1274126177) & 0xffffffff
	n ^= n >> 16
	var toss := Vector3(n & 1023, (n >> 10) & 1023, (n >> 20) & 1023) / 1023.0 - Vector3.ONE * 0.5
	return toss * jag * Vector3(1.0, 0.9 if height > 0.1 else 0.0, 1.0)


## Shapes are kept by what stands in the eight cells around, rock, seen and open, or not seen,
## and by how the top is cut, which only the cell's place decides.
func _shape(cell: Vector2i) -> Shape:
	var cut := posmod(hash(cell), CUTS) if not _form.steps.is_empty() else 0
	var key := cut
	var about := PackedInt32Array()
	for side in Field.AROUND:
		var kind := _field.kind(cell + side)
		about.append(Field.ROCK if kind == Field.ENCLOSED else kind)
		key = key * 3 + about[-1]
	if not _shapes.has(key):
		_shapes[key] = _made(about, cut)
	return _shapes[key]


func _made(about: PackedInt32Array, cut: int) -> Shape:
	var shape := Shape.new()
	var before := []
	for i: int in _form.levels.size():
		var ring := _ring(about, _form.inset[i], _form.levels[i])
		for j in ring.size() if i > 0 else 0:
			var k := (j + 1) % ring.size()
			if ring[j][0] != ring[k][0] or before[j][0] != before[k][0]:
				_face(shape, [before[j][0], before[k][0], ring[k][0], ring[j][0]], ring[j][1])
		before = ring
	_top(shape, before, about, cut)
	return shape


## Closes the highest ring. Its points and those between them lie as far apart as the sides are
## divided, on this cell and the next alike, so where one ends cannot be told.
func _top(shape: Shape, ring: Array, about: PackedInt32Array, cut: int) -> void:
	var edge := PackedVector2Array()
	for point: Array in ring:
		var at := Vector2(point[0].x, point[0].z)
		if edge.is_empty() or not edge[-1].is_equal_approx(at) and not edge[0].is_equal_approx(at):
			edge.append(at)
	var points := edge.duplicate()
	var back := {-1: _form.inset[-1] if about[3] == Field.OPEN else 0.0, 1: _form.inset[-1] if about[4] == Field.OPEN else 0.0}
	var down := {-1: _form.inset[-1] if about[1] == Field.OPEN else 0.0, 1: _form.inset[-1] if about[6] == Field.OPEN else 0.0}
	for x: float in _form.steps:
		for y: float in _form.steps:
			if x - back[-1] > CLEAR and 1.0 - x - back[1] > CLEAR and y - down[-1] > CLEAR and 1.0 - y - down[1] > CLEAR:
				points.append(Vector2(x - 0.5, y - 0.5))
	# Four points of a square may be joined either way: a little push decides.
	var chance := RandomNumberGenerator.new()
	chance.seed = cut
	var pushed := PackedVector2Array()
	for i in points.size():
		pushed.append(points[i] + (Vector2(chance.randf() - 0.5, chance.randf() - 0.5) * 0.04 if i >= edge.size() else Vector2.ZERO))
	var first := shape.points.size()
	for point in points:
		_point(shape, Vector3(point.x, ring[0][0].y, point.y), Vector3.UP, 0)
	var order := Geometry2D.triangulate_delaunay(pushed)
	for t in range(0, order.size(), 3):
		var a := points[order[t]]
		var b := points[order[t + 1]]
		var c := points[order[t + 2]]
		var turn := (b - a).cross(c - a)
		if absf(turn) > 0.0001 and Geometry2D.is_point_in_polygon((a + b + c) / 3.0, edge):
			shape.order.append_array([first + order[t], first + order[t + (1 if turn > 0.0 else 2)], first + order[t + (2 if turn > 0.0 else 1)]])


## A strip of wall between two rings, clockwise from outside: lower two, then upper two.
static func _face(shape: Shape, corners: Array, shared: int) -> void:
	var first := shape.points.size()
	var along: Vector3 = corners[1] - corners[0]
	var outward := Vector3(along.z, 0.0, -along.x).normalized()
	for corner: Vector3 in corners:
		_point(shape, corner, outward, shared)
	shape.order.append_array([first, first + 2, first + 3, first, first + 1, first + 2])


static func _point(shape: Shape, at: Vector3, normal: Vector3, shared: int) -> void:
	shape.points.append(at)
	shape.normals.append(normal)
	shape.sides.append(Vector2(shared, 0.0))


## Points clockwise from the north-west at height `y`, each with whether the stretch after it
## faces another wall. Only sides towards seen floor stand back by `inset`: a side towards land
## not seen says nothing of what is there.
func _ring(about: PackedInt32Array, inset: float, y: float) -> Array:
	var beside := [about[1], about[4], about[6], about[3]]
	var corners := [about[0], about[2], about[7], about[5]]
	var points := []
	for i in 4:
		var along := Vector2(SIDES[(i + 1) % 4])
		var outward := Vector2(SIDES[i])
		var from := (outward - along) * 0.5
		var past: int = beside[(i + 3) % 4]
		var next: int = beside[(i + 1) % 4]
		var joined: bool = beside[i] == Field.ROCK
		var shared := int(joined)
		var back := inset if beside[i] == Field.OPEN else 0.0
		if joined and past == Field.ROCK and corners[i] == Field.OPEN:
			# The inner corner of a room.
			points.append([_at(from + along * inset - outward * inset, y), 0])
			points.append([_at(from + along * inset, y), shared])
		else:
			points.append([_at(from + along * (inset if past == Field.OPEN else 0.0) - outward * back, y), shared])
		for step: float in _form.steps:
			points.append([_at(from + along * step - outward * back, y), shared])
		if joined and next == Field.ROCK and corners[(i + 1) % 4] == Field.OPEN:
			points.append([_at(from + along * (1.0 - inset), y), 0])
	return points


static func _at(p: Vector2, y: float) -> Vector3:
	return Vector3(p.x, y, p.y)
