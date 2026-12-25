extends SceneTree

const Kit := preload("res://explore/v1_look/kit.gd")
const Plants := preload("res://plants/plants.gd")
const Valley := preload("res://explore/v1_look/tests/valley.gd")
const Runner := preload("res://explore/tests/case_runner.gd")


func _initialize() -> void:
	Runner.run(self, [_seams, _batches, _corner_blends, _edge_normals, _empty, _height, _frontier, _pine_radius, _pine_spans], func() -> void: pass,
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
		elif child is MultiMeshInstance3D and not child.has_meta("far_lod"):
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


## Every tree and rock has a slot of its own in a batch of its own mesh, and no batch reaches past
## its square, wherever the chunk is clipped. Grass keeps one batch a mesh for the chunk.
func _batches() -> String:
	var world := GocchaExplore.frontier(7)
	var area := Rect2i(Vector2i.ZERO, world.area_size())
	var dice := RandomNumberGenerator.new()
	dice.seed = 11
	var whole := world.terrain(area.position, area.size)
	for i in whole.natural.size():
		whole.natural[i] = whole.natural_names.find("tree") if dice.randf() < 0.3 else whole.natural_names.find("")
		if dice.randf() < 0.2:
			whole.ground[i] = whole.ground_names.find("rock")
	var most := 0
	for turn in 24:
		var bounds := Rect2i(dice.randi_range(-4, area.size.x - 1), dice.randi_range(-4, area.size.y - 1), dice.randi_range(1, 40), dice.randi_range(1, 40))
		var chunk := Kit.chunk(whole, bounds)
		var origin := Vector2i(chunk.position.x, chunk.position.z)
		var squares := {}
		var taken := {}
		var failure := ""
		var targets: Dictionary = chunk.get_meta("targets", {})
		for cell: Vector2i in targets:
			for record: Array in targets[cell]:
				var batch: MultiMeshInstance3D = record[3]
				var slot := [batch, record[4]]
				if batch.get_parent() != chunk or batch.multimesh.mesh != record[2] or record[4] >= batch.multimesh.instance_count or taken.has(slot):
					failure = "what stands in %s has no slot of its own" % cell
				taken[slot] = true
				if squares.get_or_add(batch, (cell - origin) / Kit.BATCH) != (cell - origin) / Kit.BATCH:
					failure = "a batch reaches from square %s into that of %s" % [squares[batch], cell]
				var far_mesh := Plants.far_of(record[2])
				var far_batch: MultiMeshInstance3D = record[6] if record.size() > 6 else null
				if (far_mesh != null) != (far_batch != null):
					failure = "far LOD batch mismatch at %s" % cell
				elif far_batch != null and (far_batch.multimesh.mesh != far_mesh or far_batch.multimesh.instance_count != batch.multimesh.instance_count \
						or batch.visibility_range_end != Plants.far_from() or far_batch.visibility_range_begin != Plants.far_from()):
					failure = "far LOD range or mesh mismatch at %s" % cell
		var slots := 0
		var far_slots := 0
		var expected_far := 0
		var grass := {}
		for node in chunk.get_children():
			if node is MultiMeshInstance3D and node.has_meta("meadow"):
				if grass.has(node.multimesh.mesh):
					failure = "grass of one mesh is parted"
				grass[node.multimesh.mesh] = true
			elif node is MultiMeshInstance3D and node.has_meta("far_lod"):
				far_slots += node.multimesh.instance_count
			elif node is MultiMeshInstance3D:
				slots += node.multimesh.instance_count
				if Plants.far_of(node.multimesh.mesh) != null:
					expected_far += node.multimesh.instance_count
		if slots != taken.size() or far_slots != expected_far:
			failure = "%d slots (far %d/%d) for %d trees and rocks" % [slots, far_slots, expected_far, taken.size()]
		most = maxi(most, squares.size())
		chunk.free()
		if failure != "":
			return "%s: %s" % [bounds, failure]
	return "" if most > 16 else "no chunk of the frontier was parted"


## Each of the four cells can be unseen. Its absence must not dilute the visible
## road and water shares. The bridge's palette order is local to the data.
func _corner_blends() -> String:
	var bounds := Rect2i(0, 0, 2, 2)
	var data := Valley.terrain(bounds)
	data.ground_names = PackedStringArray(["unknown", "water", "road", "grass"])
	data.natural.fill(0)
	for mask in 16:
		var seen := 0
		for i in 4:
			var known := (mask & (1 << i)) != 0
			data.ground[i] = [1, 2, 3, 2][i] if known else 0
			seen += int(known)
		var grid := Kit.Grid.new(data, 0.3)
		grid.build(bounds, {})
		var road := float(data.ground.count(2)) / maxi(1, seen)
		var water := float(data.ground.count(1)) / maxi(1, seen)
		if not grid.blend[4].is_equal_approx(Vector2(water, road)) or not grid.colors[4].is_equal_approx(Color(road, 0, 0, 0)):
			return "wrong corner blend with visibility mask %d" % mask
	return ""


## A slope rising one step east and three south. At the world's edge
## the normal spans just one step along the clipped axis.
func _edge_normals() -> String:
	var bounds := Rect2i(0, 0, 2, 3)
	var data := Valley.terrain(bounds)
	for i in data.heights.size():
		data.heights[i] = i
	var grid := Kit.Grid.new(data, 0.3)
	grid.build(bounds, {})
	for z in 4:
		for x in 3:
			var dx := 1 if x == 0 or x == 2 else 2
			var dz := 3 if z == 0 or z == 3 else 6
			var expected := Vector3(-dx * 0.3, 2, -dz * 0.3).normalized()
			if not grid.normals[z * 3 + x].is_equal_approx(expected):
				return "wrong ground normal at (%d, %d)" % [x, z]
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


## Approach box spans in Vegetation stay aligned with the plant catalog and generated pine meshes.
func _pine_spans() -> String:
	var count: int = Kit.Vegetation.PINES.size()
	if Kit.Vegetation.HEIGHTS.size() != count or Kit.Vegetation.LOWEST.size() != count:
		return "pine span tables disagree with PINES count"
	var by_id := {}
	for shape: Dictionary in Plants.row("pine").shapes:
		by_id[shape.id] = shape
	for variant in count:
		var id: String = Kit.Vegetation.PINES[variant]
		if not by_id.has(id):
			return "catalog is missing pine shape %s" % id
		var shape: Dictionary = by_id[id]
		var tip: float = Kit.Vegetation.HEIGHTS[variant] / 32.0
		var bottom: float = Kit.Vegetation.LOWEST[variant] / 32.0
		var top: float = Kit.Vegetation.pine(variant).get_aabb().end.y
		if absf(tip - float(shape.height)) > 0.03 or absf(tip - top) > 0.03:
			return "pine %s HEIGHTS %.3f disagrees with catalog %.3f / mesh %.3f" % [id, tip, float(shape.height), top]
		if bottom <= 0.0 or bottom > float(shape.clear) or bottom >= tip - 0.35:
			return "pine %s LOWEST %.3f disagrees with catalog clear %.3f and tip %.3f" % [id, bottom, float(shape.clear), tip]
	return ""
