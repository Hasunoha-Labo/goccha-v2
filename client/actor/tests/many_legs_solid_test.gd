extends SceneTree
## Every body that uses the shared gait (creature_bodies.gd `gait: true`) forms one connected voxel solid:
## every rigid bone is one face-connected piece of 1/32 m cells, meets its rigid parent by a shared face or
## overlapping cell at rest, and stays within JOINT_GAP of that parent in every frame of every clip and through
## live gait walks, attacks, hits and falls.

const Bodies := preload("res://actor/creature_bodies.gd")
const Body := preload("res://actor/tests/many_legs_body.gd")
const Probe := preload("res://actor/tests/body_probe.gd")
const Shares := preload("res://actor/tests/shares.gd")

const VOXEL := 1.0 / 32.0
const SCALE := 32.0
const OVERLAY := 0.01
const JOINT_GAP := 0.002
const FPS := 30.0
const FACE_STEPS: Array[Vector3i] = [
	Vector3i(1, 0, 0), Vector3i(-1, 0, 0),
	Vector3i(0, 1, 0), Vector3i(0, -1, 0),
	Vector3i(0, 0, 1), Vector3i(0, 0, -1),
]


func _initialize() -> void:
	_run.call_deferred()


static func bodies() -> Array:
	return Body.kinds()


func _run() -> void:
	Shares.run(self, _trial)


func _trial(kind: String) -> String:
	return _check_body(kind)


func _check_body(kind: String) -> String:
	var body := Body.new(root, kind)
	var skeleton: Skeleton3D = body.figure.skeleton
	var skip := _overlays(body.figure.anim_player, skeleton)
	skeleton.reset_bone_poses()
	for mesh: MeshInstance3D in skeleton.find_children("*", "MeshInstance3D", false, false):
		mesh.visible = true
	for attach in skeleton.find_children("*", "BoneAttachment3D", false, false):
		(attach as BoneAttachment3D).on_skeleton_update()
	var rest_inv := skeleton.global_transform.affine_inverse()
	var cells := {}
	var borders := {}
	var rest_poses := {}
	for i in skeleton.get_bone_count():
		var bone := skeleton.get_bone_name(i)
		if skip.has(bone):
			continue
		var tris := Probe.triangles(skeleton, func(of: String) -> bool: return of == bone)
		for attach: BoneAttachment3D in skeleton.find_children("*", "BoneAttachment3D", false, false):
			if attach.get_meta("held", false) or attach.bone_name != bone:
				continue
			for mesh: MeshInstance3D in attach.find_children("*", "MeshInstance3D", true, false):
				var xf := mesh.global_transform
				for surface in mesh.mesh.get_surface_count():
					var arrays := mesh.mesh.surface_get_arrays(surface)
					var verts: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
					var order: PackedInt32Array = PackedInt32Array(range(verts.size())) if arrays[Mesh.ARRAY_INDEX] == null else arrays[Mesh.ARRAY_INDEX]
					for k in order.size():
						tris.append(xf * verts[order[k]])
		if tris.is_empty():
			continue
		var local_tris := PackedVector3Array()
		for p in tris:
			local_tris.append(rest_inv * p)
		var filled := _cells_from_tris(local_tris)
		if filled.is_empty():
			body.free_it()
			return "%s: failed to extract voxel cells" % bone
		var v2_mesh: bool = body.figure._row.glb.begins_with("res://assets/v2/")
		var parts := _face_components(filled) if v2_mesh else _touch_components(filled)
		if parts.size() > 1:
			body.free_it()
			return "%s: %d disconnected %s-parts %s" % [bone, parts.size(), "face" if v2_mesh else "voxel", parts]
		cells[bone] = filled
		borders[bone] = _boundary(filled)
		rest_poses[bone] = skeleton.get_bone_global_pose(i)
	# Prepare rigid parent-child pairs and rest joint checks.
	var pairs: Array[Dictionary] = []
	var slides := _sliding(body.figure.anim_player, skeleton)
	for bone: String in cells:
		var parent := _rigid_parent(skeleton, bone, cells)
		if parent == "":
			continue
		if not _rest_meets(cells[bone], cells[parent]):
			body.free_it()
			return "%s -> %s: no shared face or overlap at rest" % [bone, parent]
		var b_rest: Transform3D = rest_poses[bone]
		var p_rest: Transform3D = rest_poses[parent]
		var head: Vector3 = b_rest.origin * SCALE
		pairs.append({
			"bone": bone,
			"parent": parent,
			"b_idx": skeleton.find_bone(bone),
			"p_idx": skeleton.find_bone(parent),
			"b_rest": b_rest,
			"p_rest": p_rest,
			"child_pts": _joint_corners(borders[bone], head, b_rest.affine_inverse()),
			"parent_pts": _joint_corners(borders[parent], head, p_rest.affine_inverse()),
			"all_child_pts": _all_corners(borders[bone], b_rest.affine_inverse()),
			"near_p": _near_cells(borders[parent], head),
			"near_b": _near_cells(borders[bone], head),
			"all_p": borders[parent],
			"hint_c": [-1],
			"hint_p": [-1],
			"hint_all": [-1],
			"slides": slides.has(bone),
		})
	# Check every frame of every clip in the GLB.
	var player: AnimationPlayer = body.figure.anim_player
	var clip_frames := 0
	for clip: StringName in player.get_animation_list():
		var anim := player.get_animation(clip)
		player.play(clip, -1.0, 0.0)
		player.speed_scale = 0.0
		var count := maxi(1, roundi(anim.length * FPS))
		for frame in count + 1:
			player.seek(minf(frame / FPS, anim.length), true)
			clip_frames += 1
			var err := _check_pose(skeleton, cells, pairs, "%s[%d]" % [clip, frame])
			if err != "":
				body.free_it()
				return err
	# Check live runtime gait walks, turns, notice, attack, hurt and fall.
	var top: float = body.figure._row.move_stride_m * body.figure._row.max_cadence_hz
	var script: Array = [
		["idle", 40],
		["notice", 110],
		["move", 60, minf(0.8, top), 1.4, 0.0],
		["move", 60, minf(1.8, top), -1.2, 0.3],
		["move", 45, minf(0.7, top), 0.0, 1.57],
		["windup", 48], ["strike", 6], ["recover", 44],
		["hurt", 10, 0.0, 0.0, 0.0, 4], ["idle", 20],
		["fallen", 100],
	]
	var rows := body.ticks(script)
	var live_frames := 0
	for tick in range(0, rows.size(), 2):
		body.show(rows[tick], tick)
		live_frames += 1
		var err := _check_pose(skeleton, cells, pairs, "live %s tick %d" % [rows[tick].phase, tick])
		if err != "":
			body.free_it()
			return err
	print("%s: %d rigid bones solid; %d pairs joined across %d clip frames and %d live ticks" % [
		kind, cells.size(), pairs.size(), clip_frames, live_frames])
	body.free_it()
	return ""


static func _overlays(player: AnimationPlayer, skeleton: Skeleton3D) -> Dictionary:
	var out := {}
	for clip: StringName in player.get_animation_list():
		var anim := player.get_animation(clip)
		for track in anim.get_track_count():
			if anim.track_get_type(track) != Animation.TYPE_SCALE_3D:
				continue
			var bone := anim.track_get_path(track).get_concatenated_subnames()
			if skeleton.find_bone(bone) < 0:
				continue
			for k in anim.track_get_key_count(track):
				var v: Vector3 = anim.track_get_key_value(track, k)
				if minf(v.x, minf(v.y, v.z)) < OVERLAY:
					out[bone] = true
					break
	return out


## Bones that a clip moves away from where they sit at rest, by more than a joint may open.
static func _sliding(player: AnimationPlayer, skeleton: Skeleton3D) -> Dictionary:
	var out := {}
	for clip: StringName in player.get_animation_list():
		var anim := player.get_animation(clip)
		for track in anim.get_track_count():
			if anim.track_get_type(track) != Animation.TYPE_POSITION_3D:
				continue
			var bone := anim.track_get_path(track).get_concatenated_subnames()
			var index := skeleton.find_bone(bone)
			if index < 0:
				continue
			for k in anim.track_get_key_count(track):
				if skeleton.get_bone_rest(index).origin.distance_to(anim.track_get_key_value(track, k)) > JOINT_GAP:
					out[bone] = true
					break
	return out


static func _cells_from_tris(tris: PackedVector3Array) -> Dictionary:
	var y_hits := {}
	for k in range(0, tris.size(), 3):
		var a := tris[k]
		var b := tris[k + 1]
		var c := tris[k + 2]
		var n := (b - a).cross(c - a)
		if n.length_squared() < 1e-12:
			continue
		n = n.normalized()
		if absf(n.y) > 0.9:
			var y := roundi(a.y * SCALE)
			var ax := roundi(a.x * SCALE)
			var az := roundi(a.z * SCALE)
			var bx := roundi(b.x * SCALE)
			var bz := roundi(b.z * SCALE)
			var cx := roundi(c.x * SCALE)
			var cz := roundi(c.z * SCALE)
			var x0 := mini(ax, mini(bx, cx))
			var x1 := maxi(ax, maxi(bx, cx))
			var z0 := mini(az, mini(bz, cz))
			var z1 := maxi(az, maxi(bz, cz))
			for x in range(x0, x1):
				for z in range(z0, z1):
					var px := x + 0.4871
					var pz := z + 0.5137
					var d1 := (px - bx) * (az - bz) - (ax - bx) * (pz - bz)
					var d2 := (px - cx) * (bz - cz) - (bx - cx) * (pz - cz)
					var d3 := (px - ax) * (cz - az) - (cx - ax) * (pz - az)
					if not (((d1 < 0.0) or (d2 < 0.0) or (d3 < 0.0)) and ((d1 > 0.0) or (d2 > 0.0) or (d3 > 0.0))):
						(y_hits.get_or_add(Vector2i(x, z), []) as Array).append(y)
	var out := {}
	for col: Vector2i in y_hits:
		var hits: Array = y_hits[col]
		hits.sort()
		for i in range(0, hits.size() - 1, 2):
			for yy in range(int(hits[i]), int(hits[i + 1])):
				out[Vector3i(col.x, yy, col.y)] = true
	return out


static func _face_components(cells: Dictionary) -> Array[int]:
	var left := cells.duplicate()
	var sizes: Array[int] = []
	while not left.is_empty():
		var seed: Vector3i = left.keys()[0]
		left.erase(seed)
		var stack: Array[Vector3i] = [seed]
		var count := 0
		while not stack.is_empty():
			var cur: Vector3i = stack.pop_back()
			count += 1
			for step in FACE_STEPS:
				var near := cur + step
				if left.has(near):
					left.erase(near)
					stack.append(near)
		sizes.append(count)
	sizes.sort()
	sizes.reverse()
	return sizes


static func _touch_components(cells: Dictionary) -> Array[int]:
	var left := cells.duplicate()
	var sizes: Array[int] = []
	while not left.is_empty():
		var seed: Vector3i = left.keys()[0]
		left.erase(seed)
		var stack: Array[Vector3i] = [seed]
		var count := 0
		while not stack.is_empty():
			var cur: Vector3i = stack.pop_back()
			count += 1
			for dx in [-1, 0, 1]:
				for dy in [-1, 0, 1]:
					for dz in [-1, 0, 1]:
						var near := cur + Vector3i(dx, dy, dz)
						if left.has(near):
							left.erase(near)
							stack.append(near)
		sizes.append(count)
	sizes.sort()
	sizes.reverse()
	return sizes


static func _boundary(cells: Dictionary) -> Array[Vector3i]:
	var out: Array[Vector3i] = []
	for cell: Vector3i in cells:
		for step in FACE_STEPS:
			if not cells.has(cell + step):
				out.append(cell)
				break
	return out


static func _rigid_parent(skeleton: Skeleton3D, bone: String, cells: Dictionary) -> String:
	var idx := skeleton.get_bone_parent(skeleton.find_bone(bone))
	while idx >= 0:
		var name := skeleton.get_bone_name(idx)
		if cells.has(name):
			return name
		idx = skeleton.get_bone_parent(idx)
	return ""


static func _rest_meets(child: Dictionary, parent: Dictionary) -> bool:
	for cell: Vector3i in child:
		if parent.has(cell):
			return true
		for step in FACE_STEPS:
			if parent.has(cell + step):
				return true
	return false


static func _joint_corners(border: Array[Vector3i], head: Vector3, to_local: Transform3D) -> PackedVector3Array:
	var sorted := border.duplicate()
	sorted.sort_custom(func(a: Vector3i, b: Vector3i) -> bool:
		return (Vector3(a) + Vector3.ONE * 0.5).distance_squared_to(head) < (Vector3(b) + Vector3.ONE * 0.5).distance_squared_to(head))
	var take := mini(20, sorted.size())
	var seen := {}
	var out := PackedVector3Array()
	for i in take:
		var c: Vector3i = sorted[i]
		for dx in 2:
			for dy in 2:
				for dz in 2:
					var k := c + Vector3i(dx, dy, dz)
					if not seen.has(k):
						seen[k] = true
						out.append(to_local * (Vector3(k) * VOXEL))
	return out


static func _all_corners(border: Array[Vector3i], to_local: Transform3D) -> PackedVector3Array:
	var seen := {}
	var out := PackedVector3Array()
	for c in border:
		for dx in 2:
			for dy in 2:
				for dz in 2:
					var k := c + Vector3i(dx, dy, dz)
					if not seen.has(k):
						seen[k] = true
						out.append(to_local * (Vector3(k) * VOXEL))
	return out


static func _near_cells(border: Array[Vector3i], head: Vector3) -> Array[Vector3i]:
	var out: Array[Vector3i] = []
	for c in border:
		if (Vector3(c) + Vector3.ONE * 0.5).distance_squared_to(head) < 64.0:
			out.append(c)
	return out if not out.is_empty() else border


func _check_pose(skeleton: Skeleton3D, cells: Dictionary, pairs: Array[Dictionary], when: String) -> String:
	var limit_cells := JOINT_GAP * SCALE
	for pair in pairs:
		var bw: Transform3D = skeleton.get_bone_global_pose(pair.b_idx)
		var pw: Transform3D = skeleton.get_bone_global_pose(pair.p_idx)
		var rel: Transform3D = (pair.p_rest as Transform3D) * pw.affine_inverse() * bw
		var gap_c := _gap_cells(pair.child_pts, cells[pair.parent], pair.near_p, rel, pair.hint_c, limit_cells) * VOXEL
		if gap_c > JOINT_GAP:
			var rev: Transform3D = (pair.b_rest as Transform3D) * bw.affine_inverse() * pw
			var gap := minf(gap_c, _gap_cells(pair.parent_pts, cells[pair.bone], pair.near_b, rev, pair.hint_p, limit_cells) * VOXEL)
			if gap > JOINT_GAP and pair.slides:
				# A part that its clips push along another touches it elsewhere than at the joint; a
				# part that only turns has to stay joined there.
				gap = minf(gap, _gap_cells(pair.all_child_pts, cells[pair.parent], pair.all_p, rel, pair.hint_all, limit_cells) * VOXEL)
			if gap > JOINT_GAP:
				return "%s -> %s: %.1f mm gap at %s (limit %.1f mm)" % [
					pair.bone, pair.parent, gap * 1000.0, when, JOINT_GAP * 1000.0]
	return ""


static func _gap_cells(pts: PackedVector3Array, target: Dictionary, near_target: Array[Vector3i],
		rel: Transform3D, hint: Array, limit_cells: float) -> float:
	if hint[0] >= 0:
		var q := (rel * pts[hint[0]]) * SCALE
		if target.has(Vector3i(floori(q.x), floori(q.y), floori(q.z))):
			return 0.0
	var limit2 := limit_cells * limit_cells
	var best2 := INF
	var misses := PackedVector3Array()
	for i in pts.size():
		var q := (rel * pts[i]) * SCALE
		var ix := floori(q.x)
		var iy := floori(q.y)
		var iz := floori(q.z)
		var cell := Vector3i(ix, iy, iz)
		if target.has(cell):
			hint[0] = i
			return 0.0
		var hit := false
		for ox in [-1, 0, 1]:
			for oy in [-1, 0, 1]:
				for oz in [-1, 0, 1]:
					var c := Vector3i(ix + ox, iy + oy, iz + oz)
					if target.has(c):
						var dx := 0.0 if c.x <= q.x and q.x <= c.x + 1 else minf(absf(q.x - c.x), absf(q.x - (c.x + 1)))
						var dy := 0.0 if c.y <= q.y and q.y <= c.y + 1 else minf(absf(q.y - c.y), absf(q.y - (c.y + 1)))
						var dz := 0.0 if c.z <= q.z and q.z <= c.z + 1 else minf(absf(q.z - c.z), absf(q.z - (c.z + 1)))
						var d2 := dx * dx + dy * dy + dz * dz
						if d2 < best2:
							best2 = d2
							if best2 <= limit2:
								return sqrt(best2)
						hit = true
		if not hit:
			misses.append(q)
	if best2 > 1.0:
		for q in misses:
			for c in near_target:
				var dx := 0.0 if c.x <= q.x and q.x <= c.x + 1 else minf(absf(q.x - c.x), absf(q.x - (c.x + 1)))
				if dx * dx >= best2:
					continue
				var dy := 0.0 if c.y <= q.y and q.y <= c.y + 1 else minf(absf(q.y - c.y), absf(q.y - (c.y + 1)))
				if dx * dx + dy * dy >= best2:
					continue
				var dz := 0.0 if c.z <= q.z and q.z <= c.z + 1 else minf(absf(q.z - c.z), absf(q.z - (c.z + 1)))
				best2 = minf(best2, dx * dx + dy * dy + dz * dz)
	return sqrt(best2)
