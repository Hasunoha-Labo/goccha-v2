extends RefCounted
## The walls of a floor below ground: joined bodies of rock or masonry, one mesh for each piece
## of floor. A mesh holds the walls at their full height; the shaders read from the field's
## texture which form of each to draw, so only new land builds meshes.

const Field := preload("res://explore/cave/cave_field.gd")
const Look := preload("res://explore/cave/cave_look.gd")
const Cracks := preload("res://explore/cave/cave_cracks.gd")
const SetIn := preload("res://explore/cave/cave_set_in.gd")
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

## A body of walls: of masonry with a given neighbourhood, about the middle of its cell, or of the
## rock of a piece of floor.
class Shape:
	var points := PackedVector3Array()
	var normals := PackedVector3Array()
	## UV2 of each point. The first is 1 for a face towards another wall, which shows where the other
	## is low, 2 for what closes rock where it is cut, else 0; the second is the ground's height.
	var sides := PackedVector2Array()
	var order := PackedInt32Array()
	## The wall each point belongs to, the cracks over it, and how light the stone is there.
	var cells := PackedVector2Array()
	var laid := PackedFloat32Array()
	var tones := PackedColorArray()


## What gives rock its shape; null where people built.
var _rock: GocchaRock
var cracks: Cracks
## What stands in place of a wall, as [piece, how it is turned], by its cell.
var set_in: Dictionary[Vector2i, Array] = {}
var _field: Field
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
	cracks = Cracks.new(field)
	if look.stone != Look.BUILT:
		_rock = GocchaRock.cut(Look.HEIGHT) if look.stone == Look.CUT else GocchaRock.laid(Look.HEIGHT)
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
	made.set_shader_parameter("rock", _rock != null)
	made.set_shader_parameter("picked", look.stone == Look.CUT)
	made.set_shader_parameter("crack_depth", Look.LAID_CRACKS if look.stone == Look.LAID else 1.0)
	made.set_shader_parameter("jag", Look.JAG if _rock == null else 0.0)
	made.set_shader_parameter("low", low())
	made.set_shader_parameter("tall", Look.HEIGHT)
	made.set_shader_parameter("crack_picture", preload(Look.CRACKS))
	made.set_shader_parameter("dark_from", Look.WALL_DARK_FROM)
	made.set_shader_parameter("dark_colour", Look.DARK)
	made.set_shader_parameter("veil", _field.texture)


## The share of a wall's height that stays when it is seen through.
func low() -> float:
	return Look.LOW if _rock == null else float(GocchaRock.FOOT) / GocchaRock.SLABS


func set_darkness(picture: Texture2D) -> void:
	for first: ShaderMaterial in _materials.values():
		var step := first
		while step != null:
			step.set_shader_parameter("darkness", picture)
			step = step.next_pass


## Builds the walls of the cells in `bounds` into `chunk`, whose origin is the first of them.
## `ground` answers the height of the ground in the middle of a cell.
func build(chunk: Node3D, bounds: Rect2i, ground: Callable) -> void:
	var walls: Array[Vector2i] = []
	var standing: Dictionary[String, Array] = {}
	for y in range(bounds.position.y, bounds.end.y):
		for x in range(bounds.position.x, bounds.end.x):
			var cell := Vector2i(x, y)
			_solids.erase(cell)
			if not _field.is_wall(cell):
				continue
			var level: float = ground.call(cell)
			_ground[cell] = level
			if set_in.has(cell):
				standing.get_or_add(set_in[cell][0], []).append(stand(cell, level).translated(-chunk.position))
			else:
				walls.append(cell)
	for piece in standing:
		_stand(chunk, piece, standing[piece])
	if walls.is_empty():
		return
	var body := _body(bounds, walls)
	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = body.points
	arrays[Mesh.ARRAY_NORMAL] = body.normals
	arrays[Mesh.ARRAY_TEX_UV] = body.cells
	arrays[Mesh.ARRAY_TEX_UV2] = body.sides
	arrays[Mesh.ARRAY_COLOR] = body.tones
	arrays[Mesh.ARRAY_CUSTOM0] = body.laid
	arrays[Mesh.ARRAY_INDEX] = body.order
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays, [], {},
			Mesh.ARRAY_CUSTOM_RGBA_FLOAT << Mesh.ARRAY_FORMAT_CUSTOM0_SHIFT)
	for part: String in PARTS:
		var node := MeshInstance3D.new()
		node.mesh = mesh
		_add(chunk, node, part, part)


## The bodies of `walls`, all in `bounds`, about the corner it begins at.
func _body(bounds: Rect2i, walls: Array[Vector2i]) -> Shape:
	return _of_masonry(bounds, walls) if _rock == null else _of_rock(bounds, walls)


func _of_rock(bounds: Rect2i, walls: Array[Vector2i]) -> Shape:
	var known := PackedByteArray()
	var around := bounds.grow(1)
	for y in range(around.position.y, around.end.y):
		for x in range(around.position.x, around.end.x):
			known.append(mini(_field.kind(Vector2i(x, y)), Field.ROCK))
	var cells := PackedVector2Array()
	var grounds := PackedFloat32Array()
	var over := PackedFloat32Array()
	for cell in walls:
		cells.append(cell)
		grounds.append(_ground[cell])
		over.append_array(cracks.over(cell))
	var told := _rock.mesh(bounds, known, cells, grounds, over)
	var body := Shape.new()
	body.points = told.places.to_vector3_array()
	body.normals = told.normals.to_vector3_array()
	body.cells = told.cells.to_vector2_array()
	body.sides = told.kinds.to_vector2_array()
	body.laid = told.over.to_float32_array()
	body.tones = told.tones.to_color_array()
	body.order = told.triangles.to_int32_array()
	return body


func _of_masonry(bounds: Rect2i, walls: Array[Vector2i]) -> Shape:
	var body := Shape.new()
	for cell in walls:
		var shape := _shape(cell)
		var first := body.points.size()
		var level := _ground[cell]
		var at := Vector3(cell.x - bounds.position.x + 0.5, level, cell.y - bounds.position.y + 0.5)
		body.points.append_array(Transform3D(Basis.IDENTITY, at) * shape.points)
		body.normals.append_array(shape.normals)
		body.sides.append_array(Transform2D(0.0, Vector2(0.0, level)) * shape.sides)
		var own := PackedVector2Array()
		own.resize(shape.points.size())
		own.fill(Vector2(cell))
		body.cells.append_array(own)
		var over := cracks.over(cell)
		for i in shape.points.size():
			body.laid.append_array(over)
		for i in shape.order:
			body.order.append(first + i)
	body.tones.resize(body.points.size())
	body.tones.fill(Color.WHITE)
	return body


## Where what stands in place of the wall in `cell` is, on ground so high.
func stand(cell: Vector2i, level: float) -> Transform3D:
	return Transform3D(set_in[cell][1], Vector3(cell.x + 0.5, level, cell.y + 0.5))


## The pieces that stand in place of walls, all of one kind in `places`.
func _stand(chunk: Node3D, piece: String, places: Array) -> void:
	var batch := MultiMesh.new()
	batch.transform_format = MultiMesh.TRANSFORM_3D
	batch.mesh = SetIn.mesh(piece)
	batch.instance_count = places.size()
	for i in places.size():
		batch.set_instance_transform(i, places[i])
	for part: String in PARTS:
		var node := MultiMeshInstance3D.new()
		node.multimesh = batch
		_add(chunk, node, part, "%s_%s" % [piece, part])


func _add(chunk: Node3D, node: GeometryInstance3D, part: String, title: String) -> void:
	node.name = title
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
		_solids[cell] = _solids_of(cell)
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


func _solids_of(cell: Vector2i) -> Array:
	var body := _body(Rect2i(cell, Vector2i.ONE), [cell])
	return [_solid(cell, body, false, true), _solid(cell, body, false, false), _solid(cell, body, true, true)]


## The wall in `cell` as drawn, in world space: whole, or what stays of it where it is `cut`, with or
## without its faces towards other walls. wall.gdshaderinc vertex() draws the same.
func _solid(cell: Vector2i, body: Shape, cut: bool, shared: bool) -> ArrayMesh:
	var level := _ground[cell]
	var points := PackedVector3Array()
	for point in body.points:
		var height := lowered(point.y - level, _rock != null, low()) if cut else point.y - level
		var at := Vector3(cell.x + point.x, level + height, cell.y + point.z)
		points.append(at if _rock != null else at + stray(at, height, Look.JAG))
	var order := PackedInt32Array()
	for t in range(0, body.order.size(), 3):
		var i := body.order[t]
		if (shared or body.sides[i].x != 1.0) and stays(body.sides[i].x, body.normals[i], body.points[i].y - level, cut, _rock != null, low()):
			order.append_array(body.order.slice(t, t + 3))
	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = points
	arrays[Mesh.ARRAY_INDEX] = order
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	return mesh


## How high a point of a wall lies where the wall is seen through: rock is cut across, masonry
## pressed flat.
static func lowered(height: float, rock: bool, share: float) -> float:
	if rock:
		return minf(height, Look.HEIGHT * share)
	return height * share if height > 0.0 else height


## Whether a face of a wall is there, `cut` or whole: a point of it lies `height` above the ground.
## Of rock that is cut, what lies level above the cut goes, and a lid closes it.
static func stays(kind: float, normal: Vector3, height: float, cut: bool, rock: bool, share: float) -> bool:
	if kind == 2.0:
		return cut
	return not cut or not rock or normal.y < 0.5 or height < Look.HEIGHT * share + 0.001


## wall.gdshaderinc stray(), in the same 32-bit integers.
static func stray(at: Vector3, height: float, jag: float) -> Vector3:
	var q := Vector3i((at * 24.0 + Vector3.ONE * 0.37).floor())
	var n := ((q.x * 73856093) ^ (q.y * 19349663) ^ (q.z * 83492791)) & 0xffffffff
	n = ((n ^ (n >> 13)) * 1274126177) & 0xffffffff
	n ^= n >> 16
	var toss := Vector3(n & 1023, (n >> 10) & 1023, (n >> 20) & 1023) / 1023.0 - Vector3.ONE * 0.5
	return toss * jag * Vector3(1.0, 0.9 if height > 0.1 else 0.0, 1.0)


## Shapes are kept by what stands in the eight cells around: rock, seen and open, or not seen.
func _shape(cell: Vector2i) -> Shape:
	var key := 0
	var about := PackedInt32Array()
	for side in Field.AROUND:
		about.append(mini(_field.kind(cell + side), Field.ROCK))
		key = key * 3 + about[-1]
	if not _shapes.has(key):
		_shapes[key] = _made(about)
	return _shapes[key]


func _made(about: PackedInt32Array) -> Shape:
	var shape := Shape.new()
	var before := []
	for i: int in Look.LEVELS.size():
		var ring := _ring(about, Look.INSET[i], Look.LEVELS[i])
		for j in ring.size() if i > 0 else 0:
			var k := (j + 1) % ring.size()
			if ring[j][0] != ring[k][0] or before[j][0] != before[k][0]:
				_face(shape, [before[j][0], before[k][0], ring[k][0], ring[j][0]], ring[j][1])
		before = ring
	_top(shape, before)
	return shape


## Closes the highest ring, with no longer slivers than its corners make needful: they stray, and
## the light breaks along every edge between two triangles.
func _top(shape: Shape, ring: Array) -> void:
	var edge := PackedVector2Array()
	for point: Array in ring:
		var at := Vector2(point[0].x, point[0].z)
		if edge.is_empty() or not edge[-1].is_equal_approx(at) and not edge[0].is_equal_approx(at):
			edge.append(at)
	var first := shape.points.size()
	for point in edge:
		_point(shape, Vector3(point.x, ring[0][0].y, point.y), Vector3.UP, 0)
	var order := Geometry2D.triangulate_delaunay(edge)
	for t in range(0, order.size(), 3):
		var a := edge[order[t]]
		var b := edge[order[t + 1]]
		var c := edge[order[t + 2]]
		var turn := (b - a).cross(c - a)
		# It fills the hollows of the ring too.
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
		if joined and past != Field.OPEN and corners[i] == Field.OPEN:
			# The inner corner of a room. Where the next side is not seen yet the corner stays,
			# but the wall beside this one ends here, and both need the same points on their joint.
			points.append([_at(from + (along * inset - outward * inset if past == Field.ROCK else Vector2.ZERO), y), 0])
			points.append([_at(from + along * inset, y), shared])
		else:
			points.append([_at(from + along * (inset if past == Field.OPEN else 0.0) - outward * back, y), shared])
		if joined and next != Field.OPEN and corners[(i + 1) % 4] == Field.OPEN:
			points.append([_at(from + along * (1.0 - inset), y), 0])
	return points


static func _at(p: Vector2, y: float) -> Vector3:
	return Vector3(p.x, y, p.y)
