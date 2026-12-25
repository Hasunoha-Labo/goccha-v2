extends RefCounted
## Reads the ground as it is drawn: the triangles of the terrain's chunk meshes, sorted by
## the cell they lie in. Shares nothing with the view's own answers about the ground.

static var _cells := {}


## Height of the lowest front-facing upward triangle drawn over `point`, or INF.
static func height(terrain: Node3D, point: Vector3) -> float:
	var ground := INF
	var cell := Vector2i(floori(point.x), floori(point.z))
	var at := Vector2(point.x, point.z)
	var corners := triangles(terrain, cell)
	for t in range(0, corners.size(), 3):
		var a := corners[t]
		var b := corners[t + 1]
		var c := corners[t + 2]
		# Godot draws clockwise triangles as front faces, so ground seen from above has its
		# geometric normal pointing down; a back face would be culled and show nothing.
		if (b - a).cross(c - a).normalized().y > -0.2:
			continue
		var weights := _barycentric(at, a, b, c)
		if weights.x < -1e-5 or weights.y < -1e-5 or weights.z < -1e-5:
			continue
		ground = minf(ground, a.y * weights.x + b.y * weights.y + c.y * weights.z)
	return ground


## How far from the body a drawn face still carries it, as far as its soles span along a
## flight, and how much room it has over its head: what feet stand on where the terrain
## leaves a cell open for a stair mouth.
const REACH := 0.14
const HEADROOM := 1.2

static var _faces := {}


## Height of what the feet at `point` stand on as drawn: the terrain's ground, or where the
## terrain leaves the cell open, an upward face of the cell's perceived drawing that carries
## them (one within `reach` at the height nearest theirs). If a face over the very point lies
## within HEADROOM above that, the feet are inside the drawing and that face is returned.
## INF where nothing is drawn.
static func standing(view: Node3D, point: Vector3, reach := REACH) -> float:
	var ground := height(view.terrain, point)
	if ground != INF:
		return ground
	var cell := Vector2i(floori(point.x), floori(point.z))
	var node := view.land.get_node_or_null("Cell_%d_%d" % [cell.x, cell.y]) as MeshInstance3D
	if node == null or node.mesh == null:
		return INF
	var faces := upward_faces(node)
	var carried := INF
	for dz in [-reach, 0.0, reach]:
		for dx in [-reach, 0.0, reach]:
			for h: float in heights_under(faces, Vector2(point.x + dx, point.z + dz)):
				if absf(h - point.y) < absf(carried - point.y):
					carried = h
	if carried == INF:
		return INF
	var inside := carried
	for h: float in heights_under(faces, Vector2(point.x, point.z)):
		if h > carried + 0.002 and h < carried + HEADROOM:
			inside = maxf(inside, h)
	return inside


## True where the terrain draws no ground over the middle of `cell` although the land is there.
static func open(view: Node3D, cell: Vector2i) -> bool:
	return chunk_over(view.terrain, cell) != null and height(view.terrain, Vector3(cell.x + 0.5, 0.0, cell.y + 0.5)) == INF


## World-space corners of the upward faces a perceived thing's node draws.
static func upward_faces(node: MeshInstance3D) -> PackedVector3Array:
	var key := [node.mesh, node.global_transform]
	if not _faces.has(key):
		var world := PackedVector3Array()
		for surface in node.mesh.get_surface_count():
			var arrays := node.mesh.surface_get_arrays(surface)
			var vertices: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
			var order: PackedInt32Array = arrays[Mesh.ARRAY_INDEX]
			if order.is_empty():
				order = PackedInt32Array(range(vertices.size()))
			for t in range(0, order.size(), 3):
				var a := node.global_transform * vertices[order[t]]
				var b := node.global_transform * vertices[order[t + 1]]
				var c := node.global_transform * vertices[order[t + 2]]
				if (b - a).cross(c - a).normalized().y < -0.2:
					world.append_array(PackedVector3Array([a, b, c]))
		_faces[key] = world
	return _faces[key]


static func heights_under(faces: PackedVector3Array, at: Vector2) -> Array[float]:
	var found: Array[float] = []
	for t in range(0, faces.size(), 3):
		var weights := _barycentric(at, faces[t], faces[t + 1], faces[t + 2])
		if weights.x >= -1e-5 and weights.y >= -1e-5 and weights.z >= -1e-5:
			found.append(faces[t].y * weights.x + faces[t + 1].y * weights.y + faces[t + 2].y * weights.z)
	return found


## The chunk drawn over `cell`, or null.
static func chunk_over(terrain: Node3D, cell: Vector2i) -> Node3D:
	for chunk: Node3D in terrain.get_children():
		var bounds: Rect2i = chunk.get_meta("bounds")
		if bounds.has_point(cell):
			return chunk
	return null


## World-space corners, three per triangle, of the ground drawn in `cell`; empty where no
## chunk is drawn.
static func triangles(terrain: Node3D, cell: Vector2i) -> PackedVector3Array:
	var chunk := chunk_over(terrain, cell)
	if chunk == null:
		return PackedVector3Array()
	var ground := chunk.get_node_or_null("Ground") as MeshInstance3D
	if ground == null:
		return PackedVector3Array()
	if not _cells.has(ground.mesh):
		var sorted := {}
		var arrays := ground.mesh.surface_get_arrays(0)
		var vertices: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
		var order: PackedInt32Array = arrays[Mesh.ARRAY_INDEX]
		for t in range(0, order.size(), 3):
			var a := vertices[order[t]]
			var b := vertices[order[t + 1]]
			var c := vertices[order[t + 2]]
			var middle := (a + b + c) / 3.0
			var local := Vector2i(floori(middle.x), floori(middle.z))
			if not sorted.has(local):
				sorted[local] = PackedVector3Array()
			sorted[local].append_array(PackedVector3Array([a, b, c]))
		_cells[ground.mesh] = sorted
	var origin: Rect2i = chunk.get_meta("bounds")
	var found: PackedVector3Array = _cells[ground.mesh].get(cell - origin.position, PackedVector3Array())
	var world := PackedVector3Array()
	for corner: Vector3 in found:
		world.append(ground.global_transform * corner)
	return world


static func _barycentric(p: Vector2, a: Vector3, b: Vector3, c: Vector3) -> Vector3:
	var a2 := Vector2(a.x, a.z)
	var v0 := Vector2(b.x, b.z) - a2
	var v1 := Vector2(c.x, c.z) - a2
	var v2 := p - a2
	var den := v0.x * v1.y - v1.x * v0.y
	if absf(den) < 1e-9:
		return Vector3(-1, -1, -1)
	var v := (v2.x * v1.y - v1.x * v2.y) / den
	var w := (v0.x * v2.y - v2.x * v0.y) / den
	return Vector3(1.0 - v - w, v, w)
