extends RefCounted
## What a screen point shows of the drawn ground: the nearest triangle of the terrain's
## chunk meshes that faces the camera, from the near plane on. An oracle for the pointer,
## made from the meshes themselves and sharing nothing with the pointer's own search.

const Kit := preload("res://explore/v1_look/kit.gd")
const OwnLook := preload("res://explore/see_through/own_look.gd")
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
## decide which it is, or grazed a cave-wall edge within TriangleMesh's 0.0001 m vertex snap.
var unsure := false
const UNSURE := 0.01
## Twice Godot's TriangleMesh vertex snap (0.0001 m): a ray grazing a cave-wall silhouette within
## this width can fall on either side of the edge between drawn float32 triangles and TriangleMesh.
const EDGE_SNAP := 0.0002


func _init(view: Node3D) -> void:
	for node: MeshInstance3D in view.land.get_children():
		var cell: Vector2i = node.get_meta("cell")
		var foot := _foot_mesh(node, cell)
		_add(foot if foot else node.mesh, node.global_transform, cell)
	if view.terrain.cave != null:
		_veil = DrawnCave.veil_of(view)
		var walls := DrawnCave.read(view)
		for part: String in walls:
			for cell: Vector2i in walls[part]:
				var faces: PackedVector3Array = walls[part][cell]
				_models.append({"bounds": _around(faces), "faces": faces, "cell": cell, "upper": part == "upper", "wall": true})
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
					var foot := _foot_mesh(chunk, cell)
					_add(foot if foot else mesh, pose, cell)


## What is solid of the thing in `cell` that is seen through, or null: its upper part shows less than
## half once it has stopped going.
static func _foot_mesh(holder: Node3D, cell: Vector2i) -> Mesh:
	var thin := holder.get_node_or_null("Thin_%d_%d" % [cell.x, cell.y])
	if thin == null or thin.get_node("Leaving").visible:
		return null
	var foot := thin.get_node("Foot")
	return foot.multimesh.mesh if foot is MultiMeshInstance3D and foot.multimesh != null else (foot as MeshInstance3D).mesh


func _add(mesh: Mesh, pose: Transform3D, cell: Vector2i) -> void:
	var sheets := mesh.get_surface_count() > 0 and OwnLook.is_of_sheets(mesh.surface_get_material(0))
	_models.append({"bounds": pose * mesh.get_aabb(), "faces": pose * mesh.get_faces(), "cell": cell, "sheets": sheets})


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
	var best_model := {}
	var near_misses: Array[Dictionary] = []
	var nearest := REACH
	unsure = false
	for model in _models:
		var is_wall: bool = model.get("wall", false)
		var bounds: AABB = model.bounds.grow(EDGE_SNAP) if is_wall else model.bounds
		if not bounds.has_point(from) and bounds.intersects_ray(from, along) == null:
			continue
		var point := first_face(model.faces, from, along, model.get("sheets", false))
		if is_wall and not point.is_finite():
			near_misses.append(model)
			continue
		# The upper part of a wall that is low shows only towards one that stands.
		if model.get("upper", false) and point.is_finite():
			var shows := DrawnCave.shows(_veil, model.cell, point)
			unsure = unsure or absf(shows - 0.5) < UNSURE
			if shows < 0.5:
				continue
		if from.distance_to(point) < nearest:
			nearest = from.distance_to(point)
			best = {"cell": model.cell, "point": point, "along": nearest}
			best_model = model
	if not unsure and (best_model.get("wall", false) or not near_misses.is_empty()):
		var u := along.cross(Vector3.UP if absf(along.y) < 0.9 else Vector3.RIGHT).normalized() * EDGE_SNAP
		var v := along.cross(u)
		var offsets: Array[Vector3] = [u, -u, v, -v]
		if best_model.get("wall", false):
			for off in offsets:
				if not first_face(best_model.faces, from + off, along).is_finite():
					unsure = true
					break
		if not unsure:
			for missed in near_misses:
				if best.has("cell") and missed.cell == best.cell:
					continue
				for off in offsets:
					var grazed := first_face(missed.faces, from + off, along)
					if grazed.is_finite() and (from + off).distance_to(grazed) < nearest:
						if missed.get("upper", false) and DrawnCave.shows(_veil, missed.cell, grazed) < 0.5:
							continue
						unsure = true
						break
				if unsure:
					break
	return best


static func first_face(faces: PackedVector3Array, from: Vector3, along: Vector3, sheets := false) -> Vector3:
	var nearest := Vector3.INF
	for i in range(0, faces.size(), 3):
		var a := faces[i]
		var b := faces[i + 1]
		var c := faces[i + 2]
		if not sheets and (b - a).cross(c - a).dot(along) <= 0.0:
			continue
		var hit: Variant = Geometry3D.ray_intersects_triangle(from, along, a, b, c)
		if hit != null and from.distance_squared_to(hit) < from.distance_squared_to(nearest):
			nearest = hit
	return nearest
