extends SceneTree
## Compare real clicks with the rendered triangles, independently of the picking targets.
const Driver := preload("res://explore/tests/driver.gd")
const CaseRunner := preload("res://explore/tests/case_runner.gd")
const DrawnHit := preload("res://explore/tests/drawn_hit.gd")
const ScriptedWorld := preload("res://explore/tests/scripted_world.gd")
const Kit := preload("res://explore/v1_look/kit.gd")
const OwnLook := preload("res://explore/see_through/own_look.gd")

var drive: Driver
var failures: Array[String] = []
var hits := 0
var misses := 0


func _initialize() -> void:
	Engine.max_fps = 30
	_run.call_deferred()


func _run() -> void:
	await CaseRunner.run(self, [_fixture, _models], _finish, func(n: int) -> String:
		return "explore picking: %d cases, %d hits and %d clear rays" % [n, hits, misses])


func _finish() -> void:
	if is_instance_valid(drive.view):
		await drive.dispose()


func _fixture() -> String:
	drive = Driver.new(self)
	drive.frame()
	var window := Vector2i(5, 30)
	var tree := Vector2i(25, 37)
	var glass := Vector3(5.65, 1.20, 30.00625)
	# Before walking up to this facade the same ray must reach public ground.
	if drive.view.land.has_node("Cell_5_30"):
		return "the fixture already shows the house"
	_check(window, glass, Vector3(1, -0.5, 0.2), false, "undiscovered glass", true)
	for waypoint: Vector2 in [Vector2(6.5, 34.5), Vector2(6.5, 30.5)]:
		var error := drive.walk_to(waypoint, func() -> String: return "")
		if error != "":
			return error
	drive.frame(0.6)
	_check(window, glass, Vector3(1, -0.5, 0.2), true, "north glass")
	var pine := _natural(tree)
	var tip: Vector3 = pine.transform.origin + Vector3.UP * pine.mesh.get_aabb().end.y
	_check(tree, tip - Vector3.UP * 0.05, Vector3(1, -0.25, 0), true, "pine tip")
	_check(tree, tip + Vector3.UP * 0.15, Vector3(1, -0.25, 0), false, "above pine")
	return "\n".join(failures)


## The dummy renderer drops instance transforms. Read the same batches just before upload.
func _natural(cell: Vector2i) -> Dictionary:
	var bounds := Rect2i(cell, Vector2i.ONE)
	var data: Dictionary = drive.view.port.terrain(bounds.grow(1))
	var batches := {}
	Kit.Grid.new(data, drive.view.port.step_size()).build(bounds, batches)
	for mesh: Mesh in batches:
		var t: Transform3D = batches[mesh][0]
		t.origin += Vector3(cell.x, 0, cell.y)
		return {"mesh": mesh, "transform": t}
	return {}


## Right-drag to face along the ray and pan the eye horizontally onto its line.
func _aim(point: Vector3, direction: Vector3) -> Vector2:
	var camera: Camera3D = drive.view.camera
	drive.tap(KEY_C)
	drive.face(Vector2(direction.x, direction.z))
	if point.y > 5.0:
		for i in 8:
			drive.wheel(MOUSE_BUTTON_WHEEL_DOWN)
	var pitch := rad_to_deg(asin(-direction.normalized().y))
	drive.drag(MOUSE_BUTTON_RIGHT, Vector2(0, (pitch - camera.pitch) / Driver.DEGREES_PER_PIXEL))
	drive.frame()
	var eye := camera.global_position
	var offset := point + direction * ((eye.y - point.y) / direction.y) - eye
	var pan := Vector2(offset.x, offset.z).rotated(deg_to_rad(camera.yaw))
	drive.drag(MOUSE_BUTTON_MIDDLE, -pan / (camera.distance * camera.PAN_PER_PIXEL))
	drive.frame()
	return camera.unproject_position(point)


func _check(cell: Vector2i, point: Vector3, direction: Vector3, hit: bool, label: String, hidden := false) -> void:
	var at := _aim(point, direction)
	var camera: Camera3D = drive.view.camera
	var along := camera.project_ray_normal(at)
	if not root.get_visible_rect().has_point(at) or along.distance_to(direction.normalized()) > 0.001:
		failures.append("%s: wanted %s through %s, got %s at %s" % [label, direction, point, along, at])
		return
	var from := camera.project_position(at, camera.near)
	var first := Vector3.INF
	if not hidden:
		var node := drive.view.land.get_node_or_null("Cell_%d_%d" % [cell.x, cell.y]) as MeshInstance3D
		var model := {"mesh": node.mesh, "transform": node.global_transform} if node else _natural(cell)
		if model.is_empty():
			failures.append("%s: missing mesh in %s" % [label, cell])
			return
		var faces: PackedVector3Array = model.transform * model.mesh.get_faces()
		var sheets: bool = model.mesh.get_surface_count() > 0 and OwnLook.is_of_sheets(model.mesh.surface_get_material(0))
		first = DrawnHit.first_face(faces, from, along, sheets)
	var ground := DrawnHit.under(drive.view.terrain, camera, at)
	if ground.is_empty() or hit != (from.distance_to(first) < ground.along):
		failures.append("%s: expected hit=%s, mesh %s, ground %s" % [label, hit, first, ground])
		return
	var issued: Array = drive.view.port.issued
	var before: Variant = issued[-1] if not issued.is_empty() else null
	drive.click(MOUSE_BUTTON_LEFT, at)
	if issued.is_empty() or is_same(before, issued[-1]) or issued[-1][0] != "move_to":
		failures.append("%s: no fresh order" % label)
		return
	var asked := Vector2(issued[-1][1]) / GocchaExplore.UNITS_PER_TILE
	if hit:
		hits += 1
		var centre := Vector2(cell) + Vector2.ONE * 0.5
		if asked.distance_to(drive.here()) >= centre.distance_to(drive.here()):
			failures.append("%s: %s is not on the near side of %s from %s" % [label, asked, cell, drive.here()])
		if Vector2i(asked.floor()) != cell or asked.distance_to(Vector2(ground.point.x, ground.point.z)) < 0.01:
			failures.append("%s: saw %s in %s, asked for %s" % [label, first, cell, asked])
	else:
		misses += 1
		if asked.distance_to(Vector2(ground.point.x, ground.point.z)) > 0.01:
			failures.append("%s: clear to %s, asked for %s" % [label, ground.point, asked])


## Isolate each model from occluders. Step across all four facade variants and
## choose four distinct pine meshes, not four copies of one mesh.
func _models() -> String:
	await drive.dispose()
	var cells := ScriptedWorld.meadow(Vector2i(60, 52))
	var trees: Array[Vector2i] = []
	for i in 4:
		var x := 6 + 13 * i
		cells[Vector2i(x, 8)].feature = "house"
		var tree := Vector2i(x, 20)
		while ((hash(tree) & 0x7fffffff) >> 5) % 4 != i:
			tree.y += 1
			if tree.y >= 34:
				return "no fixture for pine %d" % i
		trees.append(tree)
		cells[tree].feature = "tree"
	var props := {Vector2i(6, 40): "fence", Vector2i(18, 40): "stones",
			Vector2i(30, 40): "landmark", Vector2i(42, 40): "entrance", Vector2i(12, 46): "cave_mouth"}
	for cell: Vector2i in props:
		cells[cell].feature = props[cell]
	var rock := Vector2i(54, 40)
	cells[rock].ground = "rock"
	var world := ScriptedWorld.new(cells, Vector2(6.5, 10.5))
	drive = Driver.new(self, world)
	for i in 4:
		var house := Vector2i(6 + 13 * i, 8)
		world.warp(Vector2(house) + Vector2(0.5, 2.5))
		drive.frame(0.6)
		var base := Vector3(house.x, 0.3, house.y)
		_check(house, base + Vector3(0.65, 0.9, 0.00625), Vector3(1, -0.5, 0.2), true, "glass")
		_check(house, base + Vector3(0.65, 0.9, 0.99375), Vector3(1, -0.5, -0.2), true, "south facade")
		_check(house, base + Vector3(0.65, 0.9, 0.002), Vector3(1, -0.5, 0), false, "beside glass")
	var meshes := {}
	for tree in trees:
		var pine := _natural(tree)
		meshes[pine.mesh] = true
		# Probe the highest drawn triangle and the outermost branch after the instance turn;
		# rays just above, east of, or beside the crown top must reach the ground instead.
		var faces: PackedVector3Array = pine.transform * pine.mesh.get_faces()
		var peak := Vector3.DOWN
		var branch := Vector3.INF
		var east := -INF
		for j in range(0, faces.size(), 3):
			var centre := (faces[j] + faces[j + 1] + faces[j + 2]) / 3.0
			if centre.y > peak.y:
				peak = centre
			if not branch.is_finite() or centre.x > branch.x:
				branch = centre
			east = maxf(east, maxf(faces[j].x, maxf(faces[j + 1].x, faces[j + 2].x)))
		var top: float = pine.transform.origin.y + pine.mesh.get_aabb().end.y
		for ray: Vector3 in [Vector3(1, -0.25, 0), Vector3(-0.6, -0.45, 1)]:
			_check(tree, peak, ray, true, "tip")
			_check(tree, Vector3(peak.x, top + 0.15, peak.z), ray, false, "over tip")
		_check(tree, branch, Vector3(0, -3, 1), true, "turned bough")
		_check(tree, Vector3(east + 0.01, branch.y, branch.z), Vector3(0, -3, 1), false, "beside bough")
		var south := -INF
		for p: Vector3 in faces:
			if p.y >= peak.y - 0.25:
				south = maxf(south, p.z)
		_check(tree, Vector3(peak.x, peak.y - 0.03, south + 0.03), Vector3(1, -0.25, 0), false, "beside tip")
	if meshes.size() != 4:
		return "only %d pine meshes tested" % meshes.size()
	for cell: Vector2i in props:
		world.warp(Vector2(cell) + Vector2(0.5, 2.5))
		drive.frame(0.6)
		var base := Vector3(cell.x, 0.3, cell.y)
		match props[cell]:
			"fence":
				_check(cell, base + Vector3(0.5, 0.96, 0.5), Vector3(1, -0.2, 0), true, "post cap")
				_check(cell, base + Vector3(0.5, 1.02, 0.5), Vector3(1, -0.2, 0), false, "above post")
			"stones":
				_check(cell, base + Vector3(0.17, 0.08, 0.56), Vector3(0, -1, 1), true, "third stone")
				_check(cell, base + Vector3(0.88, 0.08, 0.22), Vector3(0, -1, 1), false, "beside stones")
			"landmark":
				_check(cell, base + Vector3(0.5, 8.8, 0.5), Vector3(1, -1, 0), true, "tower tip")
				_check(cell, base + Vector3(0.5, 9.0, 0.5), Vector3(1, -1, 0), false, "over tower")
			"entrance":
				_check(cell, base + Vector3(0.5, 2.17, 0.15), Vector3(0, -0.3, 1), true, "keystone")
				_check(cell, base + Vector3(0.5, 2.3, 0.15), Vector3(0, -0.3, 1), false, "over arch")
			"cave_mouth":
				_check(cell, base + Vector3(0.5, 0.35, 0.22), Vector3(0, -0.3, 1), true, "cave ledge")
				_check(cell, base + Vector3(0.5, 0.72, 0.22), Vector3(0, -0.3, 1), false, "over cave rock")
	var ridge := _natural(rock)
	var peak := Vector3.DOWN
	for p: Vector3 in ridge.mesh.get_faces():
		if p.y > peak.y:
			peak = p
	_check(rock, ridge.transform * (peak - Vector3.UP * 0.04), Vector3(1, -0.4, 0), true, "ridge")
	_check(rock, ridge.transform * (peak + Vector3.UP * 0.3), Vector3(1, -0.4, 0), false, "over ridge")
	return "\n".join(failures)
