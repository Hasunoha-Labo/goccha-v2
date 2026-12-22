extends SceneTree

const Kit := preload("res://explore/v1_look/kit.gd")
const Valley := preload("res://explore/v1_look/tests/valley.gd")
const Runner := preload("res://explore/tests/case_runner.gd")


func _initialize() -> void:
	Runner.run(self, [_seams, _empty, _height, _frontier, _pine_radius], func() -> void: pass,
			func(n: int) -> String: return "v1 terrain: %d cases" % n)


func _geometry(rect: Rect2i, instances: Dictionary) -> Dictionary:
	var data := Valley.terrain(rect.grow(1))
	var chunk := Kit.chunk(data, rect)
	var ground := {}
	var rendered := {}
	for child in chunk.get_children():
		if child is MeshInstance3D:
			var arrays: Array = child.mesh.surface_get_arrays(0)
			for i in arrays[Mesh.ARRAY_VERTEX].size():
				var point: Vector3 = arrays[Mesh.ARRAY_VERTEX][i] + chunk.position
				ground[Vector2(point.x, point.z)] = [point.y, arrays[Mesh.ARRAY_NORMAL][i],
					arrays[Mesh.ARRAY_COLOR][i], arrays[Mesh.ARRAY_TEX_UV][i], child.mesh.surface_get_material(0)]
		elif child is MultiMeshInstance3D:
			var mesh: Mesh = child.multimesh.mesh
			rendered[mesh] = rendered.get(mesh, 0) + child.multimesh.instance_count

	# The dummy renderer only exposes instance counts, not the transforms.
	# Count each (mesh, world transform) before upload, including duplicates.
	var batches := {}
	Kit.Grid.new(data, 0.3).build(rect, batches)
	for mesh: Mesh in batches:
		for t: Transform3D in batches[mesh]:
			var key := [mesh, chunk.transform * t]
			instances[key] = instances.get(key, 0) + 1
		if rendered.get(mesh) == batches[mesh].size():
			rendered.erase(mesh)
		else:
			chunk.free()
			return {}
	chunk.free()
	return ground if rendered.is_empty() else {}


func _seams() -> String:
	var expected := {}
	var whole := _geometry(Rect2i(10, 10, 20, 20), expected)
	if whole.size() < 441 + 400:
		return "incomplete ground or incorrect MultiMesh counts"
	if whole[Vector2(19.5, 16.5)][2] != Color(0, 0, 0, 0):
		return "grass acquired a path or cliff weight"
	var anchors := [Vector2(15.5, 21.5), Vector2(14.5, 14.5)] # Pine and ridge.
	for key in expected:
		var at: Vector3 = key[1].origin
		anchors.erase(Vector2(at.x, at.z))
	if not anchors.is_empty():
		return "missing known natural instances at %s" % [anchors]

	var split := {}
	var covered := {}
	for z in [10, 20]:
		for x in [10, 20]:
			var part := _geometry(Rect2i(x, z, 10, 10), split)
			if part.size() < 121 + 100:
				return "incomplete patch or incorrect MultiMesh counts"
			for point in part:
				if part[point] != whole.get(point):
					return "chunk split changed ground at %s" % point
				covered[point] = true
	if covered.size() != whole.size():
		return "chunk split lost ground vertices"
	print("natural instances: whole=%d split=%d" % [
		expected.values().reduce(func(a, b): return a + b, 0),
		split.values().reduce(func(a, b): return a + b, 0)])
	if split != expected:
		for key in expected.keys() + split.keys():
			if expected.get(key, 0) != split.get(key, 0):
				return "natural instance at %s: whole=%d split=%d" % [
					key[1].origin, expected.get(key, 0), split.get(key, 0)]
		return "chunk split changed natural instances"
	return ""


func _empty() -> String:
	var chunk := Kit.chunk({}, Rect2i(0, 0, 2, 2))
	var count := chunk.get_child_count()
	chunk.free()
	return "" if count == 0 else "empty terrain emitted geometry"


func _height() -> String:
	var entry := {"corners": Vector4i(1, 2, 3, 5)}
	for uv in [Vector2(0.75, 0.25), Vector2(0.25, 0.75)]:
		if not is_equal_approx(Kit.ground_height(entry, 0.3, uv.x, uv.y), (1 + uv.x + 2 * uv.y + minf(uv.x, uv.y)) * 0.3):
			return "ground interpolation changed"
	return ""


func _frontier() -> String:
	var world := GocchaExplore.frontier(7)
	var size := world.area_size()
	var data := world.terrain(Vector2i(-1, -1), size + Vector2i(2, 2))
	var chunk := Kit.chunk(data, Rect2i(Vector2i(-1, -1), size + Vector2i(2, 2)))
	var error := ""
	if chunk.get_meta("bounds") != Rect2i(Vector2i.ZERO, size):
		error = "clipped terrain bounds missing"
	# A grass strip runs between two paved rows in the starting town.
	var arrays: Array = chunk.get_node("Ground").mesh.surface_get_arrays(0)
	var verge := false
	for i in arrays[Mesh.ARRAY_VERTEX].size():
		var p: Vector3 = arrays[Mesh.ARRAY_VERTEX][i]
		if p.x == 3.0 and p.z == 33.5:
			verge = arrays[Mesh.ARRAY_COLOR][i].r == 0.0
	if not verge:
		error = "road material crossed the grass verge"
	var overlay := ShaderMaterial.new()
	overlay.shader = preload("res://explore/memory.gdshader")
	Kit.set_chunk_overlay(chunk, overlay)
	for node in chunk.get_children():
		if node.material_overlay != overlay:
			error = "chunk overlay did not reach every batch"
	Kit.set_chunk_overlay(chunk, null)
	for node in chunk.get_children():
		if node.material_overlay:
			error = "chunk overlay was not cleared"
	chunk.free()
	var trees := 0
	var rocks := 0
	for z in size.y:
		for x in size.x:
			var cell := Vector2i(x, z)
			var i := z * size.x + x
			var tree: bool = data.natural_names[data.natural[i]] == "tree"
			var rock: bool = data.ground_names[data.ground[i]] == "rock"
			trees += int(tree)
			rocks += int(rock)
			var targets := Kit.natural_boxes(data, cell)
			if (tree or rock) != (not targets.is_empty()):
				return "unexpected public target at %s" % cell
			for box: AABB in targets:
				if not box.has_volume() or box.position.x < x or box.position.z < z or box.end.x > x + 1 or box.end.z > z + 1:
					return "target outside owner cell at %s" % cell
	if trees == 0 or rocks == 0:
		return "frontier lacks trees or ridges"
	print("frontier: %s, %d pines, %d rocks" % [size, trees, rocks])
	return error


func _pine_radius() -> String:
	for variant in 4:
		var radius := 0.0
		for point: Vector3 in Kit.Vegetation.pine(variant).get_faces():
			radius = maxf(radius, Vector2(point.x, point.z).length())
		print("pine %d radius %s" % [variant, radius])
		if radius > 0.5:
			return "a rotated pine can extend beyond its root cell"
	return ""
