extends RefCounted
## What a screen point shows of the drawn ground: the nearest triangle of the terrain's
## chunk meshes that faces the camera, from the near plane on. An oracle for the pointer,
## made from the meshes themselves and sharing nothing with the pointer's own search.

const Kit := preload("res://explore/v1_look/kit.gd")
const DrawnGround := preload("res://explore/tests/drawn_ground.gd")
const DrawnCave := preload("res://explore/tests/drawn_cave.gd")
## How far the ray is followed [m], and in what steps the cells under it are gathered [m].
const REACH := 160.0
const GATHER := 0.5


## {cell: Vector2i, point: Vector3, along: float} for the first drawn ground under `screen`,
## or {}; `along` is the distance from the near plane.
static func under(terrain: Node3D, camera: Camera3D, screen: Vector2) -> Dictionary:
	var from := camera.project_position(screen, camera.near)
	var along := camera.project_ray_normal(screen)
	# Every cell the ray passes over lies within one cell of a point taken each half metre.
	var cells := {}
	for i in ceili(REACH / GATHER) + 1:
		var at := from + along * GATHER * i
		for x in range(floori(at.x) - 1, floori(at.x) + 2):
			for z in range(floori(at.z) - 1, floori(at.z) + 2):
				cells[Vector2i(x, z)] = true
	var best := {}
	var nearest := INF
	for cell: Vector2i in cells:
		var corners := DrawnGround.triangles(terrain, cell)
		for t in range(0, corners.size(), 3):
			var a := corners[t]
			var b := corners[t + 1]
			var c := corners[t + 2]
			# Godot draws clockwise triangles as front faces: seen from the front, the
			# geometric normal points away from the eye.
			if (b - a).cross(c - a).dot(along) <= 0.0:
				continue
			var hit: Variant = Geometry3D.ray_intersects_triangle(from, along, a, b, c)
			if hit != null and from.distance_to(hit) < nearest:
				nearest = from.distance_to(hit)
				best = {"cell": cell, "point": hit, "along": nearest}
	return best


## The dummy renderer drops instance transforms. Re-read the kit's pre-upload
## batches, independent of the view's picking index. For static test scenes only.
var _models: Array[Dictionary] = []
var _veil: Image
## Whether the last thing() met an upper part so near half gone that the texture's 256 steps
## decide which it is.
var unsure := false
const UNSURE := 0.01


func _init(view: Node3D) -> void:
	for node: MeshInstance3D in view.land.get_children():
		_add(node.mesh, node.global_transform, node.get_meta("cell"))
	if view.terrain.cave != null:
		_veil = DrawnCave.veil_of(view)
		var walls := DrawnCave.read(view)
		for part: String in walls:
			for cell: Vector2i in walls[part]:
				var faces: PackedVector3Array = walls[part][cell]
				_models.append({"bounds": _around(faces), "faces": faces, "cell": cell, "upper": part == "upper"})
	for chunk: Node3D in view.terrain.get_children():
		var bounds: Rect2i = chunk.get_meta("bounds")
		var data: Dictionary = view.port.terrain(bounds.grow(1))
		var batches := {}
		var grid := Kit.Grid.new(data, view.port.step_size())
		grid.ridges = view.terrain.cave == null
		grid.build(bounds, batches)
		for mesh: Mesh in batches:
			for local: Transform3D in batches[mesh]:
				var pose := chunk.global_transform * local
				var cell := Vector2i(floori(pose.origin.x), floori(pose.origin.z))
				var p: Vector2i = cell - data.origin
				var i: int = p.y * data.size.x + p.x
				if data.natural[i] != 0 or data.ground_names[data.ground[i]] == "rock":
					# Rock in front of a fight is taken out of its batch and drawn as its foot.
					var low := chunk.get_node_or_null("Low_%d_%d/Foot" % [cell.x, cell.y]) as MeshInstance3D
					# So is a tree, whose upper part shows less than half once it has stopped going.
					var thin := chunk.get_node_or_null("Thin_%d_%d" % [cell.x, cell.y])
					var cut: MeshInstance3D = thin.get_node("Foot") if thin and not thin.get_node("Leaving").visible else null
					_add(low.mesh if low and data.natural[i] == 0 else cut.mesh if cut and data.natural[i] != 0 else mesh, pose, cell)


func _add(mesh: Mesh, pose: Transform3D, cell: Vector2i) -> void:
	_models.append({"bounds": pose * mesh.get_aabb(), "faces": pose * mesh.get_faces(), "cell": cell})


static func _around(faces: PackedVector3Array) -> AABB:
	var box := AABB(faces[0], Vector3.ZERO)
	for point in faces:
		box = box.expand(point)
	return box


## Test all drawn models against the ray, without the pointer's cell traversal.
func thing(camera: Camera3D, screen: Vector2, from_eye := false) -> Dictionary:
	var from := camera.global_position if from_eye else camera.project_position(screen, camera.near)
	var along := camera.project_ray_normal(screen)
	var best := {}
	var nearest := REACH
	unsure = false
	for model in _models:
		var bounds: AABB = model.bounds
		if not bounds.has_point(from) and bounds.intersects_ray(from, along) == null:
			continue
		var point := first_face(model.faces, from, along)
		# The upper part of a wall that is low shows only towards one that stands.
		if model.get("upper", false) and point.is_finite():
			var shows := DrawnCave.shows(_veil, model.cell, point)
			unsure = unsure or absf(shows - 0.5) < UNSURE
			if shows < 0.5:
				continue
		if from.distance_to(point) < nearest:
			nearest = from.distance_to(point)
			best = {"cell": model.cell, "point": point, "along": nearest}
	return best


static func first_face(faces: PackedVector3Array, from: Vector3, along: Vector3) -> Vector3:
	var nearest := Vector3.INF
	for i in range(0, faces.size(), 3):
		var a := faces[i]
		var b := faces[i + 1]
		var c := faces[i + 2]
		if (b - a).cross(c - a).dot(along) <= 0.0:
			continue
		var hit: Variant = Geometry3D.ray_intersects_triangle(from, along, a, b, c)
		if hit != null and from.distance_squared_to(hit) < from.distance_squared_to(nearest):
			nearest = hit
	return nearest
