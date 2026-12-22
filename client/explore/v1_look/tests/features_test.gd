extends SceneTree

const Kit := preload("res://explore/v1_look/kit.gd")
const Runner := preload("res://explore/tests/case_runner.gd")
const FEATURES := ["stones", "house", "fence", "landmark", "entrance"]


func _initialize() -> void:
	Runner.run(self, [_perceived, _terrain], func() -> void: pass,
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
			if box.position.x < 0 or box.position.z < 0 or box.end.x > 1.00001 or box.end.z > 1.00001:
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
	if materials.size() != 2:
		return "features must share materials"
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
		for node in chunk.get_children():
			if node is MultiMeshInstance3D:
				trees += node.multimesh.instance_count
		chunk.free()
		if trees != (1 if x == 6 else 0):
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
