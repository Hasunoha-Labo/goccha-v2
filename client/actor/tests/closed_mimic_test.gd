extends SceneTree
## Guards that every disguised body in `still` (e.g. closed mimic) is identical in shape and
## colour to a real chest (`ChestView._make`), across generated headings, world places and IDs.
## Runs in CI via `just smoke` (#423).

const Creature := preload("res://actor/creature_figure.gd")
const Bodies := preload("res://actor/creature_bodies.gd")
const ChestView := preload("res://explore/chest_view.gd")

const POS_EPS := 0.0001
const COL_EPS := 0.001
const SEED := 42304


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	for check: Callable in [
		_closed_disguised_bodies_match_real_chest,
		_negative_checks_catch_regressions,
	]:
		var failure: String = check.call()
		if failure != "":
			push_error("%s: %s" % [check.get_method(), failure])
			quit(1)
			return
	print("GOCCHA_TEST_OK")
	quit()


func _disguised_kinds() -> Array[String]:
	var out: Array[String] = []
	for kind: String in Bodies.ROWS:
		if Bodies.row(kind).has("still"):
			out.append(kind)
	return out


func _visible_meshes(node: Node) -> Array[MeshInstance3D]:
	var out: Array[MeshInstance3D] = []
	for m: MeshInstance3D in node.find_children("*", "MeshInstance3D", true, false):
		if m.is_visible_in_tree():
			out.append(m)
	out.sort_custom(func(a: MeshInstance3D, b: MeshInstance3D) -> bool:
		return a.mesh.get_aabb().get_center().y < b.mesh.get_aabb().get_center().y)
	return out


func _compare(real: Node3D, mimic: Node3D) -> String:
	for m: MeshInstance3D in mimic.skeleton.find_children("*", "MeshInstance3D", false, false):
		if m.is_visible_in_tree():
			return "skinned interior mesh %s is visible while still" % m.name
	var rm := _visible_meshes(real)
	var mm := _visible_meshes(mimic)
	if rm.size() != mm.size() or rm.is_empty():
		return "visible mesh count differs: real=%d mimic=%d" % [rm.size(), mm.size()]
	for i in rm.size():
		if rm[i].mesh.get_surface_count() != mm[i].mesh.get_surface_count():
			return "mesh %d surface count differs" % i
		var rxf := rm[i].global_transform
		var mxf := mm[i].global_transform
		var rbasis := rxf.basis.orthonormalized()
		var mbasis := mxf.basis.orthonormalized()
		for s in rm[i].mesh.get_surface_count():
			var ra := rm[i].mesh.surface_get_arrays(s)
			var ma := mm[i].mesh.surface_get_arrays(s)
			var rv: PackedVector3Array = ra[Mesh.ARRAY_VERTEX]
			var mv: PackedVector3Array = ma[Mesh.ARRAY_VERTEX]
			if rv.size() != mv.size():
				return "mesh %d surface %d vertex count differs (%d vs %d)" % [i, s, rv.size(), mv.size()]
			for v in rv.size():
				var diff := (rxf * rv[v]).distance_to(mxf * mv[v])
				if diff > POS_EPS:
					return "mesh %d surface %d vertex %d differs by %.6f m" % [i, s, v, diff]
			var rn: Variant = ra[Mesh.ARRAY_NORMAL]
			var mn: Variant = ma[Mesh.ARRAY_NORMAL]
			if rn is PackedVector3Array and mn is PackedVector3Array:
				if (rn as PackedVector3Array).size() != (mn as PackedVector3Array).size():
					return "mesh %d surface %d normal count differs" % [i, s]
				for v in (rn as PackedVector3Array).size():
					if (rbasis * (rn as PackedVector3Array)[v]).distance_to(mbasis * (mn as PackedVector3Array)[v]) > 0.002:
						return "mesh %d surface %d normal %d differs" % [i, s, v]
			var rc: Variant = ra[Mesh.ARRAY_COLOR]
			var mc: Variant = ma[Mesh.ARRAY_COLOR]
			if (rc == null) != (mc == null):
				return "mesh %d surface %d vertex color presence differs" % [i, s]
			if rc is PackedColorArray and mc is PackedColorArray:
				if (rc as PackedColorArray).size() != (mc as PackedColorArray).size():
					return "mesh %d surface %d vertex color count differs" % [i, s]
				for v in (rc as PackedColorArray).size():
					if not _color_close((rc as PackedColorArray)[v], (mc as PackedColorArray)[v]):
						return "mesh %d surface %d vertex color %d differs" % [i, s, v]
			var mat_err := _compare_material(_effective_material(rm[i], s), _effective_material(mm[i], s), "mesh %d surface %d" % [i, s])
			if mat_err != "":
				return mat_err
	return ""


static func _effective_material(mesh_node: MeshInstance3D, surface: int) -> Material:
	if mesh_node.material_override != null:
		return mesh_node.material_override
	var surf_override := mesh_node.get_surface_override_material(surface)
	if surf_override != null:
		return surf_override
	return mesh_node.mesh.surface_get_material(surface)


static func _color_close(a: Color, b: Color) -> bool:
	return absf(a.r - b.r) <= COL_EPS and absf(a.g - b.g) <= COL_EPS \
			and absf(a.b - b.b) <= COL_EPS and absf(a.a - b.a) <= COL_EPS


static func _compare_material(a: Material, b: Material, label: String) -> String:
	if (a == null) != (b == null):
		return "%s material presence differs" % label
	if a == null:
		return ""
	if a.get_class() != b.get_class():
		return "%s material class differs (%s vs %s)" % [label, a.get_class(), b.get_class()]
	if a is BaseMaterial3D and b is BaseMaterial3D:
		var ba := a as BaseMaterial3D
		var bb := b as BaseMaterial3D
		if not _color_close(ba.albedo_color, bb.albedo_color):
			return "%s albedo_color differs (%s vs %s)" % [label, ba.albedo_color, bb.albedo_color]
		if absf(ba.roughness - bb.roughness) > COL_EPS or absf(ba.metallic - bb.metallic) > COL_EPS:
			return "%s roughness/metallic differs" % label
		if ba.emission_enabled != bb.emission_enabled or (ba.emission_enabled and not _color_close(ba.emission, bb.emission)):
			return "%s emission differs" % label
		if ba.vertex_color_use_as_albedo != bb.vertex_color_use_as_albedo:
			return "%s vertex_color_use_as_albedo differs" % label
		if ba.albedo_texture != bb.albedo_texture:
			return "%s albedo_texture differs" % label
	return ""


func _closed_disguised_bodies_match_real_chest() -> String:
	var kinds := _disguised_kinds()
	if kinds.is_empty():
		return "no disguised body with `still` found in creature_bodies.gd"
	var rng := RandomNumberGenerator.new()
	rng.seed = SEED
	var cv := ChestView.new()
	root.add_child(cv)
	var real: Node3D = cv._make(1)
	var checked := 0
	for kind: String in kinds:
		for id in [1, 2, 7]:
			var mimic: Node3D = Creature.new(kind, id)
			root.add_child(mimic)
			for trial in 12:
				var pos := Vector3(rng.randf_range(-10.0, 10.0), 0.0, rng.randf_range(-10.0, 10.0))
				var heading := rng.randf_range(-PI, PI) if trial > 0 else 0.0
				real.position = pos
				real.rotation = Vector3(0.0, heading, 0.0)
				mimic.present(pos, {"phase": "still", "heading": heading, "phase_start_tick": 0}, 0.0, 0.0, trial * 0.25)
				var err := _compare(real, mimic)
				if err != "":
					mimic.free()
					cv.free()
					return "%s id=%d trial=%d (h=%.2f): %s" % [kind, id, trial, heading, err]
				checked += 1
			mimic.free()
	cv.free()
	print("closed_mimic: %d checks across %s matched ChestView in shape, normals, vertex colours and materials" % [checked, kinds])
	return ""


func _negative_checks_catch_regressions() -> String:
	var kind := _disguised_kinds()[0]
	var cv := ChestView.new()
	root.add_child(cv)
	var real: Node3D = cv._make(1)
	var mimic: Node3D = Creature.new(kind, 1)
	root.add_child(mimic)
	real.position = Vector3.ZERO
	real.rotation = Vector3.ZERO
	mimic.present(Vector3.ZERO, {"phase": "still", "heading": 0.0, "phase_start_tick": 0}, 0.0, 0.0, 0.0)
	# 1. Exposing skinned interior mesh must fail.
	var skin_mesh: MeshInstance3D = mimic.skeleton.find_children("*", "MeshInstance3D", false, false)[0]
	skin_mesh.visible = true
	var err1 := _compare(real, mimic)
	skin_mesh.visible = false
	if err1 == "":
		mimic.free()
		cv.free()
		return "negative check 1 failed: visible skinned mesh was not caught"
	# 2. Nudging lid rotation by 5 deg must fail.
	var lid: int = mimic.bone_index["lid"]
	var orig_rot: Quaternion = mimic.skeleton.get_bone_pose_rotation(lid)
	mimic.skeleton.set_bone_pose_rotation(lid, orig_rot * Quaternion(Vector3.RIGHT, deg_to_rad(5.0)))
	for attach in mimic.skeleton.find_children("*", "BoneAttachment3D", false, false):
		(attach as BoneAttachment3D).on_skeleton_update()
	var err2 := _compare(real, mimic)
	mimic.skeleton.set_bone_pose_rotation(lid, orig_rot)
	for attach in mimic.skeleton.find_children("*", "BoneAttachment3D", false, false):
		(attach as BoneAttachment3D).on_skeleton_update()
	if err2 == "":
		mimic.free()
		cv.free()
		return "negative check 2 failed: 5 deg lid shift was not caught"
	# 3. Tinting a visible chest material must fail.
	var vis := _visible_meshes(mimic)[0]
	var orig_mat := _effective_material(vis, 0)
	var tinted: BaseMaterial3D = orig_mat.duplicate()
	tinted.albedo_color = tinted.albedo_color.lightened(0.1)
	vis.set_surface_override_material(0, tinted)
	var err3 := _compare(real, mimic)
	vis.set_surface_override_material(0, null)
	mimic.free()
	cv.free()
	if err3 == "":
		return "negative check 3 failed: material colour tint was not caught"
	print("closed_mimic: 3 negative checks caught (skin=%s | lid=%s | colour=%s)" % [err1, err2, err3])
	return ""
