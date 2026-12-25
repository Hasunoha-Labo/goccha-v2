extends SceneTree
## Every body of the list, as Godot imported it: what the list says is there, a coat reaches every
## surface, and a motion shows the same pose whatever was shown before it, so that whoever shows
## creatures needs neither a table of its own nor a branch for a kind.

const Wildlife := preload("res://wildlife/wildlife.gd")
## Between a pose Godot shows and the list, whose lengths are rounded to millimetres [m].
const NEAR := 0.0015
const MOMENTS := 5

var _wrong: Array[String] = []


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	var seen := 0
	for id: String in Wildlife.ids():
		for row: Dictionary in Wildlife.kind(id).bodies:
			_check(id, row)
			seen += 1
	if seen == 0:
		_wrong.append("the list has no bodies")
	for line in _wrong:
		push_error(line)
	if _wrong.is_empty():
		print("wildlife: %d bodies" % seen)
		print("GOCCHA_TEST_OK")
	quit(0 if _wrong.is_empty() else 1)


func _expect(right: bool, what: String) -> void:
	if not right:
		_wrong.append(what)


func _check(id: String, row: Dictionary) -> void:
	var called := "%s %s" % [id, row.stage]
	var coats: Dictionary = Wildlife.kind(id).coats
	for coat: String in coats:
		var dressed := Wildlife.body(id, row.stage, coat)
		var mesh: MeshInstance3D = dressed.find_children("*", "MeshInstance3D", true, false)[0]
		for surface in mesh.mesh.get_surface_count():
			var paint: BaseMaterial3D = mesh.get_active_material(surface)
			var wanted := Color(str(coats[coat].colours[mesh.mesh.surface_get_material(surface).resource_name.trim_prefix("vox_")]))
			_expect(_same(paint.albedo_color, wanted), "%s in %s: a surface is %s, not %s" % [called, coat, paint.albedo_color.to_html(false), wanted.to_html(false)])
			_expect(not paint.emission_enabled or _same(paint.emission, wanted), "%s in %s glows in another colour" % [called, coat])
		dressed.free()
	var body := Wildlife.body(id, row.stage)
	root.add_child(body)
	var skeleton: Skeleton3D = body.find_children("*", "Skeleton3D", true, false)[0]
	var player: AnimationPlayer = body.find_children("*", "AnimationPlayer", true, false)[0]
	var mesh: MeshInstance3D = body.find_children("*", "MeshInstance3D", true, false)[0]
	player.callback_mode_process = AnimationMixer.ANIMATION_CALLBACK_MODE_PROCESS_MANUAL
	_expect(skeleton.get_bone_count() == int(row.joints), "%s has %d joints" % [called, skeleton.get_bone_count()])
	_expect(mesh.mesh.get_surface_count() == int(row.surfaces), "%s has %d surfaces" % [called, mesh.mesh.get_surface_count()])
	var corners := 0
	for surface in mesh.mesh.get_surface_count():
		corners += (mesh.mesh as ArrayMesh).surface_get_array_index_len(surface)
	_expect(corners == 3 * int(row.triangles), "%s has %d triangles" % [called, corners / 3])
	var skin := _corners(mesh.mesh)
	var rest := _posed(skeleton, mesh, skin)
	_expect(_near(rest.position, row.low_m) and _near(rest.end, row.high_m), "%s rests in %s" % [called, rest])
	var clips := Array(player.get_animation_list())
	clips.erase("RESET")
	clips.sort()
	var listed: Array = row.motions.keys()
	listed.sort()
	_expect(clips == listed, "%s has the motions %s" % [called, clips])
	for clip: String in listed:
		if clip not in clips:
			continue
		var seconds: float = row.motions[clip].seconds
		_expect(absf(player.get_animation(clip).length - seconds) < 0.001, "%s %s lasts %f s" % [called, clip, player.get_animation(clip).length])
		var sweep := AABB(_point(row.sweep_low_m), _point(row.sweep_high_m) - _point(row.sweep_low_m)).grow(NEAR)
		for i in MOMENTS:
			_seek(player, clip, seconds * i / MOMENTS)
			var alone := _pose(skeleton)
			var shown := _posed(skeleton, mesh, skin)
			_expect(sweep.encloses(shown), "%s leaves its box in %s: %s to %s, not %s to %s" % [called, clip, shown.position, shown.end, sweep.position, sweep.end])
			for other: String in listed:
				if other != clip:
					_seek(player, other, float(row.motions[other].seconds) * 0.37)
					_seek(player, clip, seconds * i / MOMENTS)
					_expect(_pose(skeleton) == alone, "%s: something of %s is left in %s" % [called, other, clip])
	body.free()


## Shows a moment of a motion as creature_figure.gd does: stopped, sought, applied; but it leaves
## the joints as they are, to see that no motion counts on their being put back.
static func _seek(player: AnimationPlayer, clip: String, at: float) -> void:
	player.play(clip)
	player.seek(at, true)
	player.advance(0.0)


static func _pose(skeleton: Skeleton3D) -> Array:
	return range(skeleton.get_bone_count()).map(func(i: int) -> Transform3D: return skeleton.get_bone_pose(i))


## The mesh's corners once each, as [place, joints, weights].
static func _corners(mesh: Mesh) -> Array:
	var out := {}
	for surface in mesh.get_surface_count():
		var arrays := mesh.surface_get_arrays(surface)
		var points: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
		var bones: PackedInt32Array = arrays[Mesh.ARRAY_BONES]
		var weights: PackedFloat32Array = arrays[Mesh.ARRAY_WEIGHTS]
		for i in points.size():
			out[[points[i], bones.slice(4 * i, 4 * i + 4), weights.slice(4 * i, 4 * i + 4)]] = true
	return out.keys()


## The box round the skin as the joints now carry it.
static func _posed(skeleton: Skeleton3D, mesh: MeshInstance3D, corners: Array) -> AABB:
	var carried: Array[Transform3D] = []
	for i in mesh.skin.get_bind_count():
		var bone := mesh.skin.get_bind_bone(i)
		if bone < 0:
			bone = skeleton.find_bone(mesh.skin.get_bind_name(i))
		carried.append(skeleton.get_bone_global_pose(bone) * mesh.skin.get_bind_pose(i))
	var low := Vector3.INF
	var high := -Vector3.INF
	for corner: Array in corners:
		var at := Vector3.ZERO
		var whole := 0.0
		for k in 4:
			at += carried[corner[1][k]] * (corner[0] as Vector3) * float(corner[2][k])
			whole += corner[2][k]
		at /= whole
		low = low.min(at)
		high = high.max(at)
	return AABB(low, high - low)


static func _point(row: Array) -> Vector3:
	return Vector3(row[0], row[1], row[2])


static func _near(at: Vector3, row: Array) -> bool:
	var off := (at - _point(row)).abs()
	return maxf(off.x, maxf(off.y, off.z)) <= NEAR


static func _same(a: Color, b: Color) -> bool:
	return absf(a.r - b.r) + absf(a.g - b.g) + absf(a.b - b.b) < 0.01
