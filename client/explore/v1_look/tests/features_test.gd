extends SceneTree

const Kit := preload("res://explore/v1_look/kit.gd")
const Runner := preload("res://explore/tests/case_runner.gd")
const FEATURES := ["stones", "house", "fence", "landmark", "entrance", "shaft", "cave_mouth"]


func _initialize() -> void:
	Runner.run(self, [_perceived, _stones_are_where_they_are_drawn, _terrain], func() -> void: pass,
			func(n: int) -> String: return "v1 features: %d cases" % n)


func _perceived() -> String:
	var entry := {"corners": Vector4i(1, 2, 1, 2), "visible": false}
	for kind in ["", "tree", "rock", "unknown"]:
		entry.feature = kind
		if Kit.feature_mesh(entry, 0) != null or not Kit.feature_boxes(entry, 0).is_empty():
			return "unexpected perceived mesh for " + kind
	var materials := {}
	for kind in FEATURES:
		entry.feature = kind
		for variant in 4:
			var mesh := Kit.feature_mesh(entry, variant)
			if not mesh or mesh.get_surface_count() == 0:
				return "missing " + kind
			var box := mesh.get_aabb()
			var max_lo := Vector2(-1.00001, -2.00001) if kind == "cave_mouth" else Vector2.ZERO
			var max_hi := Vector2(2.00001, 1.00001) if kind == "cave_mouth" else Vector2(1.00001, 1.00001)
			if box.position.x < max_lo.x or box.position.z < max_lo.y or box.end.x > max_hi.x or box.end.z > max_hi.y:
				return "extends outside the perceived cell: %s %s" % [kind, box]
			var targets := Kit.feature_boxes(entry, variant)
			if targets.is_empty():
				return "no click target for " + kind
			for target: AABB in targets:
				if not box.grow(0.0001).encloses(target) or not target.has_volume():
					return "click target exceeds %s mesh: %s" % [kind, target]
			for i in mesh.get_surface_count():
				var m := mesh.surface_get_material(i) as StandardMaterial3D
				if not m or not (m.emission_enabled or (m.vertex_color_use_as_albedo and m.vertex_color_is_srgb)):
					return "incompatible discovery material"
				materials[m] = true
			if kind == "landmark" and (box.end.y < 8.8 or mesh.get_surface_count() != 2):
				return "missing lantern or tower"
			if kind == "entrance" and (box.end.y < 2.0 or not _stairs(mesh)):
				return "missing arch or dark descending flight"
			if kind == "cave_mouth":
				if box.end.y > 2.0 + 0.3 or box.end.y < 1.2 + 0.3 or box.position.y > 0.3 - 0.6:
					return "a cave's mouth is no hillside outcrop over a hole: %s" % box
				for ground: String in ["grass", "dirt", "stone", "rock", "road"]:
					var g_entry := entry.duplicate()
					g_entry.ground = ground
					var g_mesh := Kit.feature_mesh(g_entry, variant)
					var g_box := g_mesh.get_aabb()
					if g_box.position.x < max_lo.x or g_box.position.z < max_lo.y or g_box.end.x > max_hi.x or g_box.end.z > max_hi.y:
						return "cave_mouth on %s extends outside outcrop footprint: %s" % [ground, g_box]
	if materials.size() != 2:
		return "features must share materials"
	return ""


## A click on the stones walks to the place nearest the player in one of their boxes. So every place in a
## box is on the top of a stone, and every stone has its box.
func _stones_are_where_they_are_drawn() -> String:
	var entry := {"feature": "stones", "corners": Vector4i.ZERO, "visible": true}
	for variant in 4:
		var drawn := Kit.feature_mesh(entry, variant).surface_get_arrays(0)
		# Each stone's top has a colour of its own, and only tops have no corner under water.
		var tops: Dictionary[Color, Array] = {}
		for i in range(0, drawn[Mesh.ARRAY_INDEX].size(), 3):
			var face := PackedVector2Array()
			for k in 3:
				var point: Vector3 = drawn[Mesh.ARRAY_VERTEX][drawn[Mesh.ARRAY_INDEX][i + k]]
				if point.y > 0.0:
					face.append(Vector2(point.x, point.z))
			if face.size() == 3:
				tops.get_or_add(drawn[Mesh.ARRAY_COLOR][drawn[Mesh.ARRAY_INDEX][i]], []).append(face)
		for box: AABB in Kit.feature_boxes(entry, variant):
			var plan := Rect2(box.position.x, box.position.z, box.size.x, box.size.z).grow(-0.0002)
			var under: Array = tops.keys().filter(func(stone: Color) -> bool:
				return [plan.position, plan.end, Vector2(plan.position.x, plan.end.y), Vector2(plan.end.x, plan.position.y)].all(
						func(corner: Vector2) -> bool: return tops[stone].any(func(face: PackedVector2Array) -> bool:
							return Geometry2D.point_is_inside_triangle(corner, face[0], face[1], face[2]))))
			if under.size() != 1:
				return "variant %d: the box %s does not lie on one stone that has no other" % [variant, plan]
			tops.erase(under[0])
		if not tops.is_empty():
			return "variant %d: %d stones have no box" % [variant, tops.size()]
	return ""


func _terrain() -> String:
	var data := {
		"origin": Vector2i(6, 3), "size": Vector2i(2, 1),
		"heights": PackedByteArray([2, 2, 2, 2, 2, 2]),
		"ground": PackedByteArray([0, 0]), "natural": PackedByteArray([1, 0]),
		"natural_names": PackedStringArray(["", "tree"]),
		"ground_names": PackedStringArray(["stone"]),
	}
	for x in [6, 7]:
		var chunk := Kit.chunk(data, Rect2i(x, 3, 1, 1))
		var trees := 0
		var far_trees := 0
		for node in chunk.get_children():
			if node is MultiMeshInstance3D:
				if node.has_meta("far_lod"):
					far_trees += node.multimesh.instance_count
				else:
					trees += node.multimesh.instance_count
		chunk.free()
		var want := 1 if x == 6 else 0
		if trees != want or far_trees != want:
			return "missing tree or halo instance drawn"
	return ""


func _stairs(mesh: Mesh) -> bool:
	var arrays := mesh.surface_get_arrays(0)
	var vertices: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
	var colors: PackedColorArray = arrays[Mesh.ARRAY_COLOR]
	for i in vertices.size():
		if vertices[i].z > 0.32 and vertices[i].y < 0.65 and colors[i].get_luminance() < 0.2:
			return true
	return false
