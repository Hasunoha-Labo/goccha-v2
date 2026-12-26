extends SceneTree
## Proves bit-exact numerical equivalence of the hoisted AttackPose._within_reach and
## FallBody._solve_hulls/_lift_hull paths over generated poses, weapons, bodies and grounds,
## worker ownership when a FallRun is dropped mid-fall without stop(), and exhaustive per-input
## invalidation and sharing of FallShape._cache_key.

const AttackPose := preload("res://actor/attack_pose.gd")
const CombatGear := preload("res://actor/combat_gear.gd")
const Creature := preload("res://actor/creature_figure.gd")
const Bodies := preload("res://actor/creature_bodies.gd")
const Figure := preload("res://actor/protagonist_figure.gd")
const RigPose := preload("res://actor/rig_pose.gd")
const Heft := preload("res://actor/weapon_heft.gd")
const Fall := preload("res://actor/fall_body.gd")
const Blow := preload("res://actor/fall_blow.gd")
const Ground := preload("res://actor/fall_ground.gd")
const Run := preload("res://actor/fall_run.gd")
const Shape := preload("res://actor/fall_shape.gd")
const Runner := preload("res://explore/tests/case_runner.gd")

var _checked := 0


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	await Runner.run(self, [
		_within_reach_is_bit_exact_over_generated_inputs,
		_fall_hulls_are_bit_exact_over_generated_bodies_and_grounds,
		_fall_run_owns_worker_when_dropped,
		_fall_shape_cache_key_tracks_every_input,
	], func() -> void: pass, func(ran: int) -> String:
		return "pose/fall equivalence: %d cases, %d checks" % [ran, _checked])


func _within_reach_is_bit_exact_over_generated_inputs() -> String:
	var rng := RandomNumberGenerator.new()
	rng.seed = 44401
	var figure := Figure.new()
	figure.auto_advance = false
	root.add_child(figure)
	var weapons: Array = [""] + Array(CombatGear.weapon_keys())
	var aparts := [-1.0, 0.0, 0.06, 0.14, 0.28, 0.48]
	var stretches := [1.0, AttackPose.STRETCH]
	for armor: String in ["", "scale_armor"]:
		for wi in weapons.size():
			figure.wear({"hand": weapons[wi], "body": armor})
			figure.teleport(Vector3.ZERO, float(wi) * 0.37)
			figure.advance(1.0 / 60.0)
			var pose := AttackPose.new(figure._rig, figure._gear)
			var hefts: Array = [Heft.of_key(weapons[wi]),
				Heft.of_properties(rng.randf_range(0.4, 4.0), rng.randf_range(0.15, 0.9),
					rng.randf_range(0.2, 1.4), rng.randf_range(0.05, 0.65), rng.randf_range(0.02, 0.25))]
			for h in hefts:
				pose.heft = h
				for s in stretches:
					pose._stretch = s
					var into := Transform3D(
						Basis(Vector3.UP, rng.randf_range(-PI, PI)) * Basis(Vector3.RIGHT, rng.randf_range(-0.3, 0.3)),
						Vector3(rng.randf_range(-0.5, 0.5), rng.randf_range(-0.2, 0.2), rng.randf_range(-0.5, 0.5)))
					for apart in aparts:
						for trial in 4:
							var grip := Vector3(rng.randf_range(-1.8, 1.8), rng.randf_range(-0.5, 2.5), rng.randf_range(-1.8, 1.8))
							var along := Vector3(rng.randf_range(-1.0, 1.0), rng.randf_range(-1.0, 1.0), rng.randf_range(-1.0, 1.0))
							along = along.normalized() if along.length_squared() > 0.001 else Vector3.UP
							var got := pose._within_reach(grip, along, apart, into)
							var ref := _ref_within_reach(pose, grip, along, apart, into)
							_checked += 1
							if got.x != ref.x or got.y != ref.y or got.z != ref.z:
								figure.free()
								return "weapon=%s armor=%s apart=%.2f: got %s != ref %s" % [weapons[wi], armor, apart, got, ref]
	figure.free()
	return ""


static func _ref_within_reach(pose: AttackPose, grip: Vector3, along: Vector3, apart: float, into: Transform3D) -> Vector3:
	for attempt in AttackPose.PASSES:
		if apart > 0.0:
			var left := pose._shoulder(0, into)
			var other := along * pose._along(grip, along, apart, into)
			grip = left + (grip - other - left).limit_length(pose._reaches(0)) + other
		var right := pose._shoulder(1, into)
		grip = right + (grip - right).limit_length(pose._reaches(1))
	return grip


func _fall_hulls_are_bit_exact_over_generated_bodies_and_grounds() -> String:
	var rng := RandomNumberGenerator.new()
	rng.seed = 44402
	var hero := Figure.new()
	hero.auto_advance = false
	root.add_child(hero)
	hero.wear({"hand": "great_sword", "body": "scale_armor"})
	hero.advance(1.0 / 60.0)
	var subjects: Array = [["hero", hero, hero.skeleton(), 0.95]]
	for kind: String in Bodies.ROWS:
		if subjects.size() >= 5:
			break
		var c := Creature.new(kind, 1)
		root.add_child(c)
		c.present(Vector3.ZERO, {"heading": 0.0, "phase": "idle", "phase_start_tick": 0}, 0.0, 1.0, 0.0)
		if c.falls_limp():
			subjects.append([kind, c, c.skeleton, 0.6])
		else:
			c.free()
	var grounds: Array = [
		["flat", func(_cell: Vector2i) -> Dictionary:
			return {"corners": Vector4.ZERO, "solid": false, "boxes": [] as Array[AABB]}],
		["slope", func(cell: Vector2i) -> Dictionary:
			var h := float(cell.x) * 0.25 + float(cell.y) * 0.12
			return {"corners": Vector4(h, h + 0.25, h + 0.12, h + 0.37), "solid": false, "boxes": [] as Array[AABB]}],
		["walled", func(cell: Vector2i) -> Dictionary:
			var boxes: Array[AABB] = []
			if cell == Vector2i(0, 0):
				boxes.append(AABB(Vector3(0.45, 0.0, -0.5), Vector3(0.2, 1.5, 1.0)))
			return {"corners": Vector4.ONE * (float(cell.x) * 0.1), "solid": false, "boxes": boxes}],
	]
	var failure := ""
	for sub: Array in subjects:
		var label: String = sub[0]
		var body: Node3D = sub[1]
		var sk: Skeleton3D = sub[2]
		var stand := RigPose.transform_under(sk, body)
		for g: Array in grounds:
			var blow := Blow.new()
			var dir := Vector3(rng.randf_range(-1.0, 1.0), rng.randf_range(-0.3, 0.2), rng.randf_range(-1.0, 1.0)).normalized()
			blow.motion = dir
			blow.toward = Vector3(dir.x, 0.0, dir.z).normalized()
			blow.at = Vector3(rng.randf_range(-0.1, 0.1), sub[3], rng.randf_range(-0.1, 0.1))
			blow.force = rng.randf_range(0.6, 1.6)
			var fall := Fall.new(sk, stand, blow, Ground.new(Vector3.ZERO, g[1]))
			var step := 0
			while not fall.ended() and step < 120:
				fall.next()
				if step % 15 == 0:
					for settle: bool in [false, true]:
						for eased: float in [0.0, 0.5, 1.0]:
							failure = _compare_solve_hulls(fall, eased, settle, "%s/%s@%d" % [label, g[0], step])
							if failure != "":
								break
						if failure != "":
							break
				if failure != "":
					break
				step += 1
			if failure != "":
				break
		if failure != "":
			break
	for sub: Array in subjects:
		(sub[1] as Node3D).free()
	return failure


func _compare_solve_hulls(fall: Fall, eased: float, settle: bool, tag: String) -> String:
	var saved_pos := fall._pos.duplicate()
	var saved_prev := fall._prev.duplicate()
	var saved_raised := fall._raised.duplicate()
	var saved_grip := fall._grip.duplicate()
	var saved_spent: Array[PackedFloat32Array] = []
	for j in fall._joints:
		saved_spent.append(j.spent.duplicate())
	var got_lifted := fall._solve_hulls(eased, settle)
	var got_pos := fall._pos.duplicate()
	var got_prev := fall._prev.duplicate()
	var got_raised := fall._raised.duplicate()
	var got_grip := fall._grip.duplicate()
	var got_spent: Array[PackedFloat32Array] = []
	for j in fall._joints:
		got_spent.append(j.spent.duplicate())
	# Restore exact pre-call state and run unhoisted reference implementation.
	fall._pos = saved_pos.duplicate()
	fall._prev = saved_prev.duplicate()
	fall._raised = saved_raised.duplicate()
	fall._grip = saved_grip.duplicate()
	for idx in fall._joints.size():
		fall._joints[idx].spent = saved_spent[idx].duplicate()
	var ref_lifted := _ref_solve_hulls(fall, eased, settle)
	_checked += 1
	var err := ""
	if got_lifted != ref_lifted:
		err = "%s: lifted %s != %s" % [tag, got_lifted, ref_lifted]
	if err == "":
		for i in got_pos.size():
			if got_pos[i].x != fall._pos[i].x or got_pos[i].y != fall._pos[i].y or got_pos[i].z != fall._pos[i].z \
					or got_prev[i].y != fall._prev[i].y or got_raised[i] != fall._raised[i] or got_grip[i] != fall._grip[i]:
				err = "%s: point %d mismatch pos %s vs %s" % [tag, i, got_pos[i], fall._pos[i]]
				break
	if err == "":
		for idx in fall._joints.size():
			var gs := got_spent[idx]
			var rs: PackedFloat32Array = fall._joints[idx].spent
			for k in gs.size():
				if gs[k] != rs[k]:
					err = "%s: joint %d spent[%d] %s != %s" % [tag, idx, k, gs[k], rs[k]]
					break
			if err != "":
				break
	# Restore snapshot so the live fall continues undisturbed.
	fall._pos = saved_pos
	fall._prev = saved_prev
	fall._raised = saved_raised
	fall._grip = saved_grip
	for idx in fall._joints.size():
		fall._joints[idx].spent = saved_spent[idx]
	return err


static func _ref_solve_hulls(fall: Fall, eased: float, settle: bool) -> bool:
	var lifted := false
	for joint in fall._joints:
		if joint.hull.is_empty() or fall._pos[joint.origin].y - fall._ground.highest >= joint.reach:
			continue
		fall._update_basis(joint)
		var up := Vector3(joint.basis.x.y, joint.basis.y.y, joint.basis.z.y)
		var heights := PackedFloat32Array()
		heights.resize(joint.hull.size())
		var lowest := 0.0
		for i in joint.hull.size():
			heights[i] = fall._clearance(joint, i, up, eased)
			lowest = minf(lowest, heights[i])
		if lowest < 0.0:
			_ref_lift_hull(fall, joint, heights, settle)
			lifted = true
	return lifted


static func _ref_lift_hull(fall: Fall, joint: Fall.Joint, heights: PackedFloat32Array, settle: bool) -> void:
	var points := PackedInt32Array([joint.origin, joint.tip, joint.side])
	var inverse := Vector3(fall._inv_mass[joint.origin], 0.0, 0.0)
	var falls := Vector3(fall._fell[joint.origin], 0.0, 0.0)
	for i in range(1, 3):
		if points[i] >= 0:
			inverse[i] = fall._inv_mass[points[i]]
			falls[i] = fall._fell[points[i]]
	var lift := Vector3.ZERO
	var touch := Vector3.ZERO
	for sweep in Fall.HULL_SWEEPS:
		for i in heights.size():
			var at := _ref_corner_span(fall, joint, joint.basis * joint.hull[i])
			var follow := Vector3(1.0 - at.x - at.y, at.x, at.y)
			var depth := -(heights[i] + follow.dot(lift))
			if depth <= 0.0:
				continue
			var held := at.clampf(-Fall.HULL_OVERHANG, 1.0 + Fall.HULL_OVERHANG)
			var hold := Vector3(1.0 - held.x - held.y, held.x, held.y)
			touch = touch.max(hold.clampf(0.0, 1.0))
			if not settle:
				depth = minf(depth, maxf(-follow.dot(falls) - joint.spent[i], 0.0))
				joint.spent[i] += depth
			lift += inverse * hold * (depth / maxf((inverse * hold).dot(follow), 0.000001))
	if settle:
		lift = lift.clampf(-Fall.HULL_PUSH_SPEED * Fall.STEP, Fall.HULL_PUSH_SPEED * Fall.STEP)
	for i in 3:
		if points[i] >= 0:
			fall._raise(points[i], lift[i], settle)
			fall._grip[points[i]] = maxf(fall._grip[points[i]], touch[i])
	if joint.brace >= 0:
		fall._raise(joint.brace, lift.x, settle)


static func _ref_corner_span(fall: Fall, joint: Fall.Joint, arm: Vector3) -> Vector2:
	if joint.tip < 0:
		return Vector2.ZERO
	var along := fall._pos[joint.tip] - fall._pos[joint.origin]
	var reach := maxf(along.length_squared(), 0.000001)
	var lever := (arm.dot(along) - arm.y * along.y) / reach
	if joint.side < 0:
		return Vector2(lever, 0.0)
	var across := fall._pos[joint.side] - fall._pos[joint.origin]
	var normal := along.cross(across)
	var area := normal.length_squared()
	if area <= 1e-10:
		return Vector2(lever, 0.0)
	var roll := normal.y * arm.cross(Vector3.UP).dot(along) / area
	return Vector2(lever - roll * along.dot(across) / reach, roll)


func _fall_run_owns_worker_when_dropped() -> String:
	if Run.active != 0:
		return "expected 0 active workers before test, got %d" % Run.active
	var flat := func(_cell: Vector2i) -> Dictionary:
		return {"corners": Vector4.ZERO, "solid": false, "boxes": [] as Array[AABB]}
	var runs: Array[Run] = []
	var works: Array[Run.Work] = []
	for i in 6:
		var body: Node3D = Figure.new() if i % 2 == 0 else Creature.new("cave_bat", i)
		if body is Figure:
			body.auto_advance = false
		root.add_child(body)
		if body is Creature:
			body.present(Vector3.ZERO, {"heading": 0.0, "phase": "idle", "phase_start_tick": 0}, 0.0, 1.0, 0.0)
		var sk: Skeleton3D = body.skeleton() if body is Figure else body.skeleton
		var blow := Blow.unseen(float(i), 0.25, 0.8)
		var run := Run.new(Fall.new(sk, RigPose.transform_under(sk, body), blow, Ground.new(Vector3.ZERO, flat)))
		runs.append(run)
		works.append(run._work)
		body.free()
	_checked += 1
	if Run.active != 6:
		runs.clear()
		return "expected 6 active workers, got %d" % Run.active
	# Drop every FallRun without calling stop(): NOTIFICATION_PREDELETE must stop and join them all.
	runs.clear()
	_checked += 1
	if Run.active != 0:
		return "dropped FallRuns left %d active workers" % Run.active
	for w in works:
		_checked += 1
		if not w.stopped:
			return "dropped FallRun worker was not marked stopped"
	# Explicit stop() + repeated stop() + drop must remain balanced at 0.
	var hero := Figure.new()
	hero.auto_advance = false
	root.add_child(hero)
	var explicit := Run.new(Fall.new(hero.skeleton(), RigPose.transform_under(hero.skeleton(), hero),
		Blow.unseen(0.0, 0.25, 0.9), Ground.new(Vector3.ZERO, flat)))
	hero.free()
	explicit.stop()
	explicit.stop()
	explicit = null
	_checked += 1
	if Run.active != 0:
		return "explicit stop + drop left active=%d" % Run.active
	return ""


func _fall_shape_cache_key_tracks_every_input() -> String:
	Shape._cache.clear()
	# 1. Two distinct ProtagonistFigure instances share one cached Shape despite distinct Skin IDs.
	var f1 := Figure.new()
	var f2 := Figure.new()
	f1.auto_advance = false
	f2.auto_advance = false
	root.add_child(f1)
	root.add_child(f2)
	f1.wear({"hand": "sword", "body": "scale_armor"})
	f2.wear({"hand": "sword", "body": "scale_armor"})
	var m1 := Shape._skinned_meshes(f1.skeleton())
	var m2 := Shape._skinned_meshes(f2.skeleton())
	var s1 := Shape.measure(f1.skeleton())
	var s2 := Shape.measure(f2.skeleton())
	_checked += 1
	if m1[0].skin.get_instance_id() == m2[0].skin.get_instance_id():
		f1.free()
		f2.free()
		return "expected distinct Skin instances across figures"
	if s1 != s2:
		f1.free()
		f2.free()
		return "two identical ProtagonistFigures missed FallShape cache"
	# Secondary bind pose mutation (as parts_sway.gd does mid-swing) keeps the same key.
	var before_sway := Shape._cache_key(f1.skeleton(), m1)
	var sway_skin: Skin = m1[0].skin
	var extra_bind := sway_skin.get_bind_count()
	sway_skin.add_bind(0, sway_skin.get_bind_pose(0))
	sway_skin.set_bind_pose(extra_bind, sway_skin.get_bind_pose(0).rotated_local(Vector3.RIGHT, 0.7))
	var after_sway := Shape._cache_key(f1.skeleton(), m1)
	_checked += 1
	# Adding a bind changes bind count, but rotating an already-present secondary bind must not change key.
	var after_add := after_sway
	sway_skin.set_bind_pose(extra_bind, sway_skin.get_bind_pose(0).rotated_local(Vector3.UP, 1.2))
	var after_turn := Shape._cache_key(f1.skeleton(), m1)
	if after_add == before_sway or after_turn != after_add:
		f1.free()
		f2.free()
		return "secondary bind pose handling wrong: add changed=%s, rotate changed=%s" % [after_add != before_sway, after_turn != after_add]
	f1.free()
	f2.free()
	# 2. Exhaustive single-input mutations on a controlled skinned skeleton.
	var mutations: Array[String] = [
		"bone_count", "bone_name", "bone_cosmetic", "bone_parent", "bone_rest_origin", "bone_rest_basis",
		"mesh_hidden", "mesh_added", "mesh_reordered", "mesh_replaced", "mesh_surface_count", "mesh_aabb",
		"skin_bind_count", "skin_bind_bone", "skin_bind_name", "skin_bind_pose_origin", "skin_bind_pose_basis",
	]
	for kind in mutations:
		var err := _check_single_mutation(kind)
		if err != "":
			return err
	# 3. Unskinned mesh returns [] and is not cached.
	var bare := _make_rig()
	var bare_sk: Skeleton3D = bare.sk
	var bare_mi: MeshInstance3D = bare.mi
	bare_mi.skin = null
	var bare_key := Shape._cache_key(bare_sk, Shape._skinned_meshes(bare_sk))
	_checked += 1
	bare_sk.free()
	if not bare_key.is_empty():
		return "unskinned mesh produced non-empty key: %s" % [bare_key]
	# 4. FIFO eviction keeps size <= MAX_CACHE and retains the newest entries.
	Shape._cache.clear()
	var newest_sk: Skeleton3D = null
	var newest_shape: Shape.Shape = null
	for i in Shape.MAX_CACHE + 6:
		var rig := _make_rig()
		var sk: Skeleton3D = rig.sk
		sk.set_bone_rest(1, Transform3D(Basis.IDENTITY, Vector3(0.0, 0.5 + float(i) * 0.01, 0.0)))
		var sh := Shape.measure(sk)
		if i == Shape.MAX_CACHE + 5:
			newest_sk = sk
			newest_shape = sh
		else:
			sk.free()
	_checked += 1
	var kept := Shape._cache.size() <= Shape.MAX_CACHE and Shape.measure(newest_sk) == newest_shape
	newest_sk.free()
	if not kept:
		return "cache eviction failed: size=%d" % Shape._cache.size()
	return ""


func _make_rig() -> Dictionary:
	var sk := Skeleton3D.new()
	sk.add_bone("root")
	sk.add_bone("limb")
	sk.set_bone_parent(1, 0)
	sk.set_bone_rest(0, Transform3D.IDENTITY)
	sk.set_bone_rest(1, Transform3D(Basis.IDENTITY, Vector3(0.0, 0.6, 0.0)))
	var mi := MeshInstance3D.new()
	mi.mesh = _make_skinned_mesh(Vector3(-0.2, 0.0, -0.2), Vector3(0.2, 0.8, 0.2))
	var skin := Skin.new()
	skin.add_bind(0, Transform3D.IDENTITY)
	skin.add_bind(1, Transform3D(Basis.IDENTITY, Vector3(0.0, -0.6, 0.0)))
	mi.skin = skin
	sk.add_child(mi)
	root.add_child(sk)
	return {"sk": sk, "mi": mi, "skin": skin}


static func _make_skinned_mesh(lo: Vector3, hi: Vector3) -> ArrayMesh:
	var mesh := ArrayMesh.new()
	_append_box_surface(mesh, lo, hi)
	return mesh


static func _append_box_surface(mesh: ArrayMesh, lo: Vector3, hi: Vector3) -> void:
	var verts := PackedVector3Array([
		Vector3(lo.x, lo.y, lo.z), Vector3(hi.x, lo.y, lo.z), Vector3(hi.x, hi.y, hi.z),
		Vector3(lo.x, lo.y, lo.z), Vector3(hi.x, hi.y, hi.z), Vector3(lo.x, hi.y, hi.z),
	])
	var bones := PackedInt32Array([0, 0, 0, 0, 0, 0, 0, 0, 1, 0, 0, 0, 0, 0, 0, 0, 1, 0, 0, 0, 1, 0, 0, 0])
	var weights := PackedFloat32Array([1, 0, 0, 0, 1, 0, 0, 0, 1, 0, 0, 0, 1, 0, 0, 0, 1, 0, 0, 0, 1, 0, 0, 0])
	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = verts
	arrays[Mesh.ARRAY_BONES] = bones
	arrays[Mesh.ARRAY_WEIGHTS] = weights
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)


func _check_single_mutation(kind: String) -> String:
	var rig := _make_rig()
	var sk: Skeleton3D = rig.sk
	var mi: MeshInstance3D = rig.mi
	var skin: Skin = rig.skin
	if kind == "mesh_reordered":
		var second := MeshInstance3D.new()
		second.mesh = _make_skinned_mesh(Vector3(-0.1, 0.1, -0.1), Vector3(0.1, 0.5, 0.1))
		second.skin = skin
		sk.add_child(second)
	elif kind == "skin_bind_name":
		skin.set_bind_bone(1, -1)
		skin.set_bind_name(1, "limb")
	var base_key := Shape._cache_key(sk, Shape._skinned_meshes(sk))
	var base_shape := Shape.measure(sk)
	match kind:
		"bone_count":
			sk.add_bone("extra")
			sk.set_bone_parent(2, 1)
			sk.set_bone_rest(2, Transform3D(Basis.IDENTITY, Vector3(0.0, 0.3, 0.0)))
		"bone_name":
			sk.set_bone_name(1, "arm")
		"bone_cosmetic":
			sk.set_bone_name(1, "eyelid_test")
		"bone_parent":
			sk.set_bone_parent(1, -1)
		"bone_rest_origin":
			sk.set_bone_rest(1, Transform3D(Basis.IDENTITY, Vector3(0.0, 0.9, 0.0)))
		"bone_rest_basis":
			sk.set_bone_rest(1, Transform3D(Basis(Vector3.UP, 0.5), Vector3(0.0, 0.6, 0.0)))
		"mesh_hidden":
			mi.visible = false
		"mesh_added":
			var extra := MeshInstance3D.new()
			extra.mesh = _make_skinned_mesh(Vector3(-0.1, 0.0, -0.1), Vector3(0.1, 0.4, 0.1))
			extra.skin = skin
			sk.add_child(extra)
		"mesh_reordered":
			sk.move_child(mi, 1)
		"mesh_replaced":
			mi.mesh = _make_skinned_mesh(Vector3(-0.2, 0.0, -0.2), Vector3(0.2, 0.8, 0.2))
		"mesh_surface_count":
			_append_box_surface(mi.mesh as ArrayMesh, Vector3(-0.1, 0.0, -0.1), Vector3(0.1, 0.3, 0.1))
		"mesh_aabb":
			(mi.mesh as ArrayMesh).clear_surfaces()
			_append_box_surface(mi.mesh as ArrayMesh, Vector3(-0.5, 0.0, -0.5), Vector3(0.5, 1.4, 0.5))
		"skin_bind_count":
			skin.add_bind(0, Transform3D.IDENTITY)
		"skin_bind_bone":
			skin.set_bind_bone(1, 0)
		"skin_bind_name":
			skin.set_bind_name(1, "root")
		"skin_bind_pose_origin":
			skin.set_bind_pose(1, Transform3D(Basis.IDENTITY, Vector3(0.3, -0.6, 0.0)))
		"skin_bind_pose_basis":
			skin.set_bind_pose(1, Transform3D(Basis(Vector3.RIGHT, 0.4), Vector3(0.0, -0.6, 0.0)))
	var next_key := Shape._cache_key(sk, Shape._skinned_meshes(sk))
	var next_shape := Shape.measure(sk)
	_checked += 1
	var err := ""
	if next_key == base_key:
		err = "mutation %s did not change FallShape._cache_key" % kind
	elif next_shape == base_shape:
		err = "mutation %s returned stale cached FallShape" % kind
	elif kind == "bone_cosmetic" and next_shape.parts.size() >= base_shape.parts.size():
		err = "bone_cosmetic did not drop cosmetic bone from measured parts"
	sk.free()
	return err
